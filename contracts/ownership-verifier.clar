;; Ownership Verifier Smart Contract
;; Handles verification and authentication of vehicle ownership transfers

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-not-found (err u200))
(define-constant err-unauthorized (err u201))
(define-constant err-invalid-transfer (err u202))
(define-constant err-pending-transfer (err u203))
(define-constant err-no-pending-transfer (err u204))
(define-constant err-expired (err u205))
(define-constant err-already-verified (err u206))
(define-constant err-invalid-input (err u207))

;; Transfer expiry period (in blocks, ~24 hours assuming 10 min blocks)
(define-constant transfer-expiry-blocks u144)

;; Data Variables
(define-data-var transfer-counter uint u0)

;; Data Maps
(define-map transfer-requests
  { transfer-id: uint }
  {
    vehicle-id: uint,
    from-owner: principal,
    to-owner: principal,
    requested-at: uint,
    status: (string-ascii 20),
    verified-at: uint,
    verification-signature: (optional (string-ascii 256))
  }
)

(define-map vehicle-transfer-history
  { vehicle-id: uint, index: uint }
  {
    transfer-id: uint,
    from-owner: principal,
    to-owner: principal,
    transferred-at: uint
  }
)

(define-map vehicle-transfer-count
  { vehicle-id: uint }
  { count: uint }
)

(define-map pending-vehicle-transfers
  { vehicle-id: uint }
  { transfer-id: uint }
)

(define-map owner-transfer-history
  { owner: principal, index: uint }
  { transfer-id: uint }
)

(define-map owner-transfer-count
  { owner: principal }
  { sent: uint, received: uint }
)

;; Private Functions
(define-private (is-transfer-expired (requested-at uint))
  (> (- stacks-block-height requested-at) transfer-expiry-blocks)
)

(define-private (get-vehicle-transfer-count-value (vehicle-id uint))
  (default-to u0 (get count (map-get? vehicle-transfer-count { vehicle-id: vehicle-id })))
)

(define-private (get-owner-transfer-counts (owner principal))
  (default-to
    { sent: u0, received: u0 }
    (map-get? owner-transfer-count { owner: owner })
  )
)

;; Read-Only Functions
(define-read-only (get-transfer-request (transfer-id uint))
  (map-get? transfer-requests { transfer-id: transfer-id })
)

(define-read-only (get-transfer-status (transfer-id uint))
  (match (get-transfer-request transfer-id)
    transfer (ok (get status transfer))
    err-not-found
  )
)

(define-read-only (get-pending-transfer (vehicle-id uint))
  (match (map-get? pending-vehicle-transfers { vehicle-id: vehicle-id })
    pending (get-transfer-request (get transfer-id pending))
    none
  )
)

(define-read-only (has-pending-transfer (vehicle-id uint))
  (is-some (map-get? pending-vehicle-transfers { vehicle-id: vehicle-id }))
)

(define-read-only (get-vehicle-transfer-history-entry (vehicle-id uint) (index uint))
  (map-get? vehicle-transfer-history { vehicle-id: vehicle-id, index: index })
)

(define-read-only (get-vehicle-transfer-count-info (vehicle-id uint))
  (ok (get-vehicle-transfer-count-value vehicle-id))
)

(define-read-only (get-owner-transfer-stats (owner principal))
  (ok (get-owner-transfer-counts owner))
)

(define-read-only (is-transfer-valid (transfer-id uint))
  (match (get-transfer-request transfer-id)
    transfer
      (if (is-transfer-expired (get requested-at transfer))
        (ok false)
        (ok (is-eq (get status transfer) "pending"))
      )
    err-not-found
  )
)

(define-read-only (get-transfer-counter)
  (var-get transfer-counter)
)

;; Public Functions
(define-public (initiate-transfer
  (vehicle-id uint)
  (current-owner principal)
  (new-owner principal)
)
  (let
    (
      (new-transfer-id (+ (var-get transfer-counter) u1))
    )
    ;; Validations
    (asserts! (is-eq tx-sender current-owner) err-unauthorized)
    (asserts! (not (is-eq current-owner new-owner)) err-invalid-input)
    (asserts! (not (has-pending-transfer vehicle-id)) err-pending-transfer)

    ;; Create transfer request
    (map-set transfer-requests
      { transfer-id: new-transfer-id }
      {
        vehicle-id: vehicle-id,
        from-owner: current-owner,
        to-owner: new-owner,
        requested-at: stacks-block-height,
        status: "pending",
        verified-at: u0,
        verification-signature: none
      }
    )

    ;; Mark as pending for this vehicle
    (map-set pending-vehicle-transfers
      { vehicle-id: vehicle-id }
      { transfer-id: new-transfer-id }
    )

    ;; Increment counter
    (var-set transfer-counter new-transfer-id)

    (ok new-transfer-id)
  )
)

(define-public (verify-transfer
  (transfer-id uint)
  (signature (string-ascii 256))
)
  (let
    (
      (transfer (unwrap! (get-transfer-request transfer-id) err-not-found))
      (vehicle-id (get vehicle-id transfer))
      (history-count (get-vehicle-transfer-count-value vehicle-id))
    )
    ;; Validations
    (asserts! (is-eq tx-sender (get to-owner transfer)) err-unauthorized)
    (asserts! (is-eq (get status transfer) "pending") err-already-verified)
    (asserts! (not (is-transfer-expired (get requested-at transfer))) err-expired)

    ;; Update transfer request
    (map-set transfer-requests
      { transfer-id: transfer-id }
      (merge transfer {
        status: "verified",
        verified-at: stacks-block-height,
        verification-signature: (some signature)
      })
    )

    ;; Add to vehicle transfer history
    (map-set vehicle-transfer-history
      { vehicle-id: vehicle-id, index: history-count }
      {
        transfer-id: transfer-id,
        from-owner: (get from-owner transfer),
        to-owner: (get to-owner transfer),
        transferred-at: stacks-block-height
      }
    )

    ;; Update vehicle transfer count
    (map-set vehicle-transfer-count
      { vehicle-id: vehicle-id }
      { count: (+ history-count u1) }
    )

    ;; Update owner transfer stats
    (let
      (
        (sender-stats (get-owner-transfer-counts (get from-owner transfer)))
        (receiver-stats (get-owner-transfer-counts (get to-owner transfer)))
      )
      (map-set owner-transfer-count
        { owner: (get from-owner transfer) }
        { sent: (+ (get sent sender-stats) u1), received: (get received sender-stats) }
      )

      (map-set owner-transfer-count
        { owner: (get to-owner transfer) }
        { sent: (get sent receiver-stats), received: (+ (get received receiver-stats) u1) }
      )
    )

    ;; Remove from pending
    (map-delete pending-vehicle-transfers { vehicle-id: vehicle-id })

    (ok true)
  )
)

(define-public (reject-transfer (transfer-id uint))
  (let
    (
      (transfer (unwrap! (get-transfer-request transfer-id) err-not-found))
    )
    ;; Either party can reject
    (asserts!
      (or
        (is-eq tx-sender (get from-owner transfer))
        (is-eq tx-sender (get to-owner transfer))
      )
      err-unauthorized
    )
    (asserts! (is-eq (get status transfer) "pending") err-invalid-transfer)

    ;; Update status
    (map-set transfer-requests
      { transfer-id: transfer-id }
      (merge transfer { status: "rejected" })
    )

    ;; Remove from pending
    (map-delete pending-vehicle-transfers { vehicle-id: (get vehicle-id transfer) })

    (ok true)
  )
)

(define-public (cancel-expired-transfer (transfer-id uint))
  (let
    (
      (transfer (unwrap! (get-transfer-request transfer-id) err-not-found))
    )
    ;; Check if expired
    (asserts! (is-transfer-expired (get requested-at transfer)) err-invalid-transfer)
    (asserts! (is-eq (get status transfer) "pending") err-invalid-transfer)

    ;; Update status
    (map-set transfer-requests
      { transfer-id: transfer-id }
      (merge transfer { status: "expired" })
    )

    ;; Remove from pending
    (map-delete pending-vehicle-transfers { vehicle-id: (get vehicle-id transfer) })

    (ok true)
  )
)

(define-public (authenticate-ownership (vehicle-id uint) (claimed-owner principal))
  (let
    (
      (history-count (get-vehicle-transfer-count-value vehicle-id))
    )
    (if (is-eq history-count u0)
      ;; No transfers yet, cannot verify from history
      (ok false)
      ;; Check most recent transfer
      (match (get-vehicle-transfer-history-entry vehicle-id (- history-count u1))
        last-transfer
          (ok (is-eq (get to-owner last-transfer) claimed-owner))
        (ok false)
      )
    )
  )
)

;; title: ownership-verifier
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

