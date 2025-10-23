;; Decentralized Reputation System - Trust Score Calculator
;; A portable reputation system that aggregates reviews across platforms

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-invalid-rating (err u102))
(define-constant err-user-not-found (err u103))
(define-constant err-platform-not-registered (err u104))
(define-constant err-already-reviewed (err u105))
(define-constant err-invalid-weight (err u106))
(define-constant err-manipulation-detected (err u107))

;; Data Variables
(define-data-var total-users uint u0)
(define-data-var total-reviews uint u0)
(define-data-var total-platforms uint u0)
(define-data-var base-score uint u500)
(define-data-var manipulation-threshold uint u10)

;; Data Maps

;; User reputation profiles
(define-map user-profiles
  { user: principal }
  {
    total-score: uint,
    review-count: uint,
    platform-count: uint,
    last-updated: uint,
    is-verified: bool,
    manipulation-flags: uint
  }
)

;; Individual reviews from platforms
(define-map reviews
  { review-id: uint }
  {
    user: principal,
    platform: principal,
    rating: uint,
    timestamp: uint,
    weight: uint,
    verified: bool
  }
)

;; Platform registry and weights
(define-map registered-platforms
  { platform: principal }
  {
    name: (string-ascii 50),
    is-active: bool,
    weight: uint,
    total-reviews: uint,
    registration-date: uint
  }
)

;; Track reviews between user and platform to prevent duplicates
(define-map user-platform-reviews
  { user: principal, platform: principal }
  { review-id: uint, reviewed: bool }
)

;; Platform authorization by contract owner
(define-map platform-authorizations
  { platform: principal }
  { authorized: bool }
)

;; Read-only functions

;; Get user's reputation profile
(define-read-only (get-user-profile (user principal))
  (ok (map-get? user-profiles { user: user }))
)

;; Get calculated trust score for a user
(define-read-only (get-trust-score (user principal))
  (let
    (
      (profile (unwrap! (map-get? user-profiles { user: user }) (err err-user-not-found)))
      (review-count (get review-count profile))
    )
    (if (> review-count u0)
      (ok (/ (get total-score profile) review-count))
      (ok (var-get base-score))
    )
  )
)

;; Get review details
(define-read-only (get-review (review-id uint))
  (ok (map-get? reviews { review-id: review-id }))
)

;; Get platform information
(define-read-only (get-platform-info (platform principal))
  (ok (map-get? registered-platforms { platform: platform }))
)

;; Check if platform is registered and active
(define-read-only (is-platform-active (platform principal))
  (match (map-get? registered-platforms { platform: platform })
    platform-data (ok (get is-active platform-data))
    (ok false)
  )
)

;; Check if user has been reviewed by platform
(define-read-only (has-platform-reviewed (user principal) (platform principal))
  (match (map-get? user-platform-reviews { user: user, platform: platform })
    review-data (ok (get reviewed review-data))
    (ok false)
  )
)

;; Get total statistics
(define-read-only (get-statistics)
  (ok {
    total-users: (var-get total-users),
    total-reviews: (var-get total-reviews),
    total-platforms: (var-get total-platforms)
  })
)

;; Public functions

;; Register a new platform (owner only)
(define-public (register-platform (platform principal) (name (string-ascii 50)) (weight uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (and (>= weight u1) (<= weight u100)) err-invalid-weight)
    (map-set registered-platforms
      { platform: platform }
      {
        name: name,
        is-active: true,
        weight: weight,
        total-reviews: u0,
        registration-date: stacks-block-height
      }
    )
    (map-set platform-authorizations { platform: platform } { authorized: true })
    (var-set total-platforms (+ (var-get total-platforms) u1))
    (ok true)
  )
)

;; Update platform status
(define-public (update-platform-status (platform principal) (is-active bool))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (let
      (
        (platform-data (unwrap! (map-get? registered-platforms { platform: platform })
          err-platform-not-registered))
      )
      (map-set registered-platforms
        { platform: platform }
        (merge platform-data { is-active: is-active })
      )
      (ok true)
    )
  )
)

;; Submit a review for a user
(define-public (submit-review (user principal) (rating uint))
  (let
    (
      (platform tx-sender)
      (review-id (var-get total-reviews))
      (platform-data (unwrap! (map-get? registered-platforms { platform: platform })
        err-platform-not-registered))
    )
    ;; Validations
    (asserts! (get is-active platform-data) err-not-authorized)
    (asserts! (and (>= rating u1) (<= rating u100)) err-invalid-rating)
    (asserts! (is-none (map-get? user-platform-reviews { user: user, platform: platform }))
      err-already-reviewed)
    
    ;; Create or update user profile
    (match (map-get? user-profiles { user: user })
      existing-profile
        (map-set user-profiles
          { user: user }
          {
            total-score: (+ (get total-score existing-profile) (* rating (get weight platform-data))),
            review-count: (+ (get review-count existing-profile) u1),
            platform-count: (+ (get platform-count existing-profile) u1),
            last-updated: stacks-block-height,
            is-verified: true,
            manipulation-flags: (get manipulation-flags existing-profile)
          }
        )
      ;; Create new profile
      (begin
        (map-set user-profiles
          { user: user }
          {
            total-score: (* rating (get weight platform-data)),
            review-count: u1,
            platform-count: u1,
            last-updated: stacks-block-height,
            is-verified: false,
            manipulation-flags: u0
          }
        )
        (var-set total-users (+ (var-get total-users) u1))
      )
    )
    
    ;; Store review
    (map-set reviews
      { review-id: review-id }
      {
        user: user,
        platform: platform,
        rating: rating,
        timestamp: stacks-block-height,
        weight: (get weight platform-data),
        verified: true
      }
    )
    
    ;; Mark as reviewed
    (map-set user-platform-reviews
      { user: user, platform: platform }
      { review-id: review-id, reviewed: true }
    )
    
    ;; Update platform stats
    (map-set registered-platforms
      { platform: platform }
      (merge platform-data { total-reviews: (+ (get total-reviews platform-data) u1) })
    )
    
    (var-set total-reviews (+ review-id u1))
    (ok review-id)
  )
)

;; Flag potential manipulation
(define-public (flag-manipulation (user principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (let
      (
        (profile (unwrap! (map-get? user-profiles { user: user }) err-user-not-found))
      )
      (map-set user-profiles
        { user: user }
        (merge profile { manipulation-flags: (+ (get manipulation-flags profile) u1) })
      )
      (ok true)
    )
  )
)

;; Verify user identity
(define-public (verify-user (user principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (let
      (
        (profile (unwrap! (map-get? user-profiles { user: user }) err-user-not-found))
      )
      (map-set user-profiles
        { user: user }
        (merge profile { is-verified: true })
      )
      (ok true)
    )
  )
)

;; Update platform weight
(define-public (update-platform-weight (platform principal) (new-weight uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (and (>= new-weight u1) (<= new-weight u100)) err-invalid-weight)
    (let
      (
        (platform-data (unwrap! (map-get? registered-platforms { platform: platform })
          err-platform-not-registered))
      )
      (map-set registered-platforms
        { platform: platform }
        (merge platform-data { weight: new-weight })
      )
      (ok true)
    )
  )
)

;; Update manipulation threshold
(define-public (update-manipulation-threshold (new-threshold uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set manipulation-threshold new-threshold)
    (ok true)
  )
)

;; title: trust-score-calculator
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

