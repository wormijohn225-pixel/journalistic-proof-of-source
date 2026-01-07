;; Journalistic Proof-of-Source Smart Contract
;; A blockchain-based verification system for authenticating media sources

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-not-found (err u103))
(define-constant err-invalid-source (err u104))
(define-constant err-already-verified (err u105))
(define-constant err-challenge-period-active (err u106))
(define-constant err-insufficient-reputation (err u107))
(define-constant err-invalid-custody-event (err u108))
(define-constant err-organization-suspended (err u109))

;; Minimum reputation required for verification
(define-constant min-reputation-threshold u50)

;; Challenge period in blocks
(define-constant challenge-period-blocks u144)

;; Data Variables
(define-data-var source-nonce uint u0)
(define-data-var organization-nonce uint u0)
(define-data-var custody-event-nonce uint u0)
(define-data-var verification-nonce uint u0)

;; Data Maps

;; Organization Registry
(define-map organizations
  { org-id: uint }
  {
    principal: principal,
    name: (string-ascii 100),
    reputation-score: uint,
    total-verifications: uint,
    registration-height: uint,
    is-active: bool,
    is-suspended: bool
  }
)

;; Principal to Organization ID mapping
(define-map principal-to-org
  { principal: principal }
  { org-id: uint }
)

;; Source Registry
(define-map sources
  { source-id: uint }
  {
    content-hash: (buff 32),
    submitter-org-id: uint,
    submission-height: uint,
    source-type: (string-ascii 50),
    metadata-uri: (string-ascii 256),
    verification-count: uint,
    challenge-count: uint,
    is-verified: bool,
    is-challenged: bool,
    confidence-score: uint
  }
)

;; Verification Records
(define-map verifications
  { verification-id: uint }
  {
    source-id: uint,
    verifier-org-id: uint,
    verification-height: uint,
    verification-notes: (string-ascii 256),
    confidence-level: uint
  }
)

;; Source to Verification mapping for quick lookups
(define-map source-verifications
  { source-id: uint, verifier-org-id: uint }
  { verification-id: uint, verified: bool }
)

;; Challenge Records
(define-map challenges
  { source-id: uint, challenger-org-id: uint }
  {
    challenge-height: uint,
    challenge-reason: (string-ascii 256),
    is-resolved: bool,
    resolution-height: uint
  }
)

;; Chain of Custody Events
(define-map custody-events
  { custody-event-id: uint }
  {
    source-id: uint,
    event-type: (string-ascii 50),
    actor-org-id: uint,
    event-height: uint,
    event-description: (string-ascii 256),
    previous-event-id: uint
  }
)

;; Source to latest custody event mapping
(define-map source-latest-custody
  { source-id: uint }
  { custody-event-id: uint }
)

;; Public Functions

;; Register a news organization
(define-public (register-organization (org-name (string-ascii 100)))
  (let
    (
      (new-org-id (+ (var-get organization-nonce) u1))
      (caller tx-sender)
    )
    (asserts! (is-none (map-get? principal-to-org { principal: caller })) err-already-exists)
    
    (map-set organizations
      { org-id: new-org-id }
      {
        principal: caller,
        name: org-name,
        reputation-score: u100,
        total-verifications: u0,
        registration-height: stacks-block-height,
        is-active: true,
        is-suspended: false
      }
    )
    
    (map-set principal-to-org
      { principal: caller }
      { org-id: new-org-id }
    )
    
    (var-set organization-nonce new-org-id)
    (ok new-org-id)
  )
)

;; Register a media source
(define-public (register-source 
    (content-hash (buff 32))
    (source-type (string-ascii 50))
    (metadata-uri (string-ascii 256))
  )
  (let
    (
      (caller tx-sender)
      (org-lookup (map-get? principal-to-org { principal: caller }))
      (new-source-id (+ (var-get source-nonce) u1))
    )
    (asserts! (is-some org-lookup) err-not-authorized)
    (let
      (
        (org-id (get org-id (unwrap-panic org-lookup)))
        (org-data (unwrap! (map-get? organizations { org-id: org-id }) err-not-found))
      )
      (asserts! (get is-active org-data) err-organization-suspended)
      (asserts! (not (get is-suspended org-data)) err-organization-suspended)
      
      (map-set sources
        { source-id: new-source-id }
        {
          content-hash: content-hash,
          submitter-org-id: org-id,
          submission-height: stacks-block-height,
          source-type: source-type,
          metadata-uri: metadata-uri,
          verification-count: u0,
          challenge-count: u0,
          is-verified: false,
          is-challenged: false,
          confidence-score: u0
        }
      )
      
      (var-set source-nonce new-source-id)
      (unwrap-panic (record-custody-event-internal new-source-id "SOURCE_REGISTERED" org-id "Initial source registration" u0))
      (ok new-source-id)
    )
  )
)

;; Verify a source
(define-public (verify-source
    (source-id uint)
    (verification-notes (string-ascii 256))
    (confidence-level uint)
  )
  (let
    (
      (caller tx-sender)
      (org-lookup (map-get? principal-to-org { principal: caller }))
    )
    (asserts! (is-some org-lookup) err-not-authorized)
    (let
      (
        (org-id (get org-id (unwrap-panic org-lookup)))
        (org-data (unwrap! (map-get? organizations { org-id: org-id }) err-not-found))
        (source-data (unwrap! (map-get? sources { source-id: source-id }) err-not-found))
        (new-verification-id (+ (var-get verification-nonce) u1))
      )
      (asserts! (get is-active org-data) err-organization-suspended)
      (asserts! (not (get is-suspended org-data)) err-organization-suspended)
      (asserts! (>= (get reputation-score org-data) min-reputation-threshold) err-insufficient-reputation)
      (asserts! (is-none (map-get? source-verifications { source-id: source-id, verifier-org-id: org-id })) err-already-verified)
      
      ;; Record verification
      (map-set verifications
        { verification-id: new-verification-id }
        {
          source-id: source-id,
          verifier-org-id: org-id,
          verification-height: stacks-block-height,
          verification-notes: verification-notes,
          confidence-level: confidence-level
        }
      )
      
      ;; Mark as verified for this org
      (map-set source-verifications
        { source-id: source-id, verifier-org-id: org-id }
        { verification-id: new-verification-id, verified: true }
      )
      
      ;; Update source verification count and confidence
      (let
        (
          (new-verification-count (+ (get verification-count source-data) u1))
          (new-confidence-score (/ (+ (* (get confidence-score source-data) (get verification-count source-data)) confidence-level) new-verification-count))
        )
        (map-set sources
          { source-id: source-id }
          (merge source-data {
            verification-count: new-verification-count,
            is-verified: true,
            confidence-score: new-confidence-score
          })
        )
      )
      
      ;; Update organization stats
      (map-set organizations
        { org-id: org-id }
        (merge org-data { total-verifications: (+ (get total-verifications org-data) u1) })
      )
      
      (var-set verification-nonce new-verification-id)
      (unwrap-panic (record-custody-event-internal source-id "SOURCE_VERIFIED" org-id verification-notes u0))
      (ok new-verification-id)
    )
  )
)

;; Challenge a source
(define-public (challenge-source
    (source-id uint)
    (challenge-reason (string-ascii 256))
  )
  (let
    (
      (caller tx-sender)
      (org-lookup (map-get? principal-to-org { principal: caller }))
    )
    (asserts! (is-some org-lookup) err-not-authorized)
    (let
      (
        (org-id (get org-id (unwrap-panic org-lookup)))
        (org-data (unwrap! (map-get? organizations { org-id: org-id }) err-not-found))
        (source-data (unwrap! (map-get? sources { source-id: source-id }) err-not-found))
      )
      (asserts! (get is-active org-data) err-organization-suspended)
      (asserts! (not (get is-suspended org-data)) err-organization-suspended)
      (asserts! (>= (get reputation-score org-data) min-reputation-threshold) err-insufficient-reputation)
      
      (map-set challenges
        { source-id: source-id, challenger-org-id: org-id }
        {
          challenge-height: stacks-block-height,
          challenge-reason: challenge-reason,
          is-resolved: false,
          resolution-height: u0
        }
      )
      
      (map-set sources
        { source-id: source-id }
        (merge source-data {
          is-challenged: true,
          challenge-count: (+ (get challenge-count source-data) u1)
        })
      )
      
      (unwrap-panic (record-custody-event-internal source-id "SOURCE_CHALLENGED" org-id challenge-reason u0))
      (ok true)
    )
  )
)

;; Record chain of custody event
(define-public (record-custody-event
    (source-id uint)
    (event-type (string-ascii 50))
    (event-description (string-ascii 256))
  )
  (let
    (
      (caller tx-sender)
      (org-lookup (map-get? principal-to-org { principal: caller }))
    )
    (asserts! (is-some org-lookup) err-not-authorized)
    (let
      (
        (org-id (get org-id (unwrap-panic org-lookup)))
        (org-data (unwrap! (map-get? organizations { org-id: org-id }) err-not-found))
        (source-data (unwrap! (map-get? sources { source-id: source-id }) err-not-found))
        (latest-custody-lookup (map-get? source-latest-custody { source-id: source-id }))
        (previous-event-id (default-to u0 (get custody-event-id latest-custody-lookup)))
      )
      (asserts! (get is-active org-data) err-organization-suspended)
      (record-custody-event-internal source-id event-type org-id event-description previous-event-id)
    )
  )
)

;; Internal custody event recorder
(define-private (record-custody-event-internal
    (source-id uint)
    (event-type (string-ascii 50))
    (org-id uint)
    (event-description (string-ascii 256))
    (previous-event-id uint)
  )
  (let
    (
      (new-custody-event-id (+ (var-get custody-event-nonce) u1))
    )
    (map-set custody-events
      { custody-event-id: new-custody-event-id }
      {
        source-id: source-id,
        event-type: event-type,
        actor-org-id: org-id,
        event-height: stacks-block-height,
        event-description: event-description,
        previous-event-id: previous-event-id
      }
    )
    
    (map-set source-latest-custody
      { source-id: source-id }
      { custody-event-id: new-custody-event-id }
    )
    
    (var-set custody-event-nonce new-custody-event-id)
    (ok new-custody-event-id)
  )
)

;; Update organization reputation (owner only)
(define-public (update-organization-reputation
    (org-id uint)
    (new-reputation uint)
  )
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (let
      (
        (org-data (unwrap! (map-get? organizations { org-id: org-id }) err-not-found))
      )
      (map-set organizations
        { org-id: org-id }
        (merge org-data { reputation-score: new-reputation })
      )
      (ok true)
    )
  )
)

;; Suspend organization (owner only)
(define-public (suspend-organization (org-id uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (let
      (
        (org-data (unwrap! (map-get? organizations { org-id: org-id }) err-not-found))
      )
      (map-set organizations
        { org-id: org-id }
        (merge org-data { is-suspended: true })
      )
      (ok true)
    )
  )
)

;; Read-Only Functions

;; Get source details
(define-read-only (get-source-details (source-id uint))
  (map-get? sources { source-id: source-id })
)

;; Get organization details
(define-read-only (get-organization-details (org-id uint))
  (map-get? organizations { org-id: org-id })
)

;; Get organization by principal
(define-read-only (get-organization-by-principal (principal-address principal))
  (match (map-get? principal-to-org { principal: principal-address })
    org-lookup (map-get? organizations { org-id: (get org-id org-lookup) })
    none
  )
)

;; Get verification details
(define-read-only (get-verification-details (verification-id uint))
  (map-get? verifications { verification-id: verification-id })
)

;; Check if source is verified by specific org
(define-read-only (is-source-verified-by-org (source-id uint) (org-id uint))
  (match (map-get? source-verifications { source-id: source-id, verifier-org-id: org-id })
    verification-data (get verified verification-data)
    false
  )
)

;; Get custody event details
(define-read-only (get-custody-event (custody-event-id uint))
  (map-get? custody-events { custody-event-id: custody-event-id })
)

;; Get latest custody event for source
(define-read-only (get-latest-custody-event (source-id uint))
  (match (map-get? source-latest-custody { source-id: source-id })
    custody-lookup (map-get? custody-events { custody-event-id: (get custody-event-id custody-lookup) })
    none
  )
)

;; Check source authenticity status
(define-read-only (check-source-authenticity (source-id uint))
  (match (map-get? sources { source-id: source-id })
    source-data 
      (ok {
        is-verified: (get is-verified source-data),
        is-challenged: (get is-challenged source-data),
        verification-count: (get verification-count source-data),
        confidence-score: (get confidence-score source-data)
      })
    err-not-found
  )
)

;; Get challenge details
(define-read-only (get-challenge-details (source-id uint) (challenger-org-id uint))
  (map-get? challenges { source-id: source-id, challenger-org-id: challenger-org-id })
)

;; Get current nonces
(define-read-only (get-source-nonce)
  (ok (var-get source-nonce))
)

(define-read-only (get-organization-nonce)
  (ok (var-get organization-nonce))
)

(define-read-only (get-verification-nonce)
  (ok (var-get verification-nonce))
)

(define-read-only (get-custody-event-nonce)
  (ok (var-get custody-event-nonce))
)

;; title: proof-of-source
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

