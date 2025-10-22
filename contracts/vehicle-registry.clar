;; Vehicle Registry Smart Contract
;; A decentralized system for managing vehicle registrations on the blockchain

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-registered (err u102))
(define-constant err-invalid-input (err u103))
(define-constant err-unauthorized (err u104))
(define-constant err-inactive (err u105))

;; Data Variables
(define-data-var vehicle-counter uint u0)

;; Data Maps
(define-map vehicles
  { vehicle-id: uint }
  {
    vin: (string-ascii 17),
    make: (string-ascii 50),
    model: (string-ascii 50),
    year: uint,
    color: (string-ascii 30),
    owner: principal,
    registration-date: uint,
    status: (string-ascii 20),
    mileage: uint,
    last-updated: uint
  }
)

(define-map vehicle-by-vin
  { vin: (string-ascii 17) }
  { vehicle-id: uint }
)

(define-map owner-vehicles
  { owner: principal, vehicle-id: uint }
  { registered: bool }
)

(define-map owner-vehicle-count
  { owner: principal }
  { count: uint }
)

;; Private Functions
(define-private (is-valid-year (year uint))
  (and (>= year u1900) (<= year u2100))
)

(define-private (is-valid-vin (vin (string-ascii 17)))
  (is-eq (len vin) u17)
)

;; Read-Only Functions
(define-read-only (get-vehicle (vehicle-id uint))
  (map-get? vehicles { vehicle-id: vehicle-id })
)

(define-read-only (get-vehicle-by-vin (vin (string-ascii 17)))
  (match (map-get? vehicle-by-vin { vin: vin })
    vehicle-data (get-vehicle (get vehicle-id vehicle-data))
    none
  )
)

(define-read-only (get-vehicle-count)
  (var-get vehicle-counter)
)

(define-read-only (get-owner-vehicle-count (owner principal))
  (default-to
    { count: u0 }
    (map-get? owner-vehicle-count { owner: owner })
  )
)

(define-read-only (is-vehicle-registered (vin (string-ascii 17)))
  (is-some (map-get? vehicle-by-vin { vin: vin }))
)

(define-read-only (get-vehicle-status (vehicle-id uint))
  (match (get-vehicle vehicle-id)
    vehicle (ok (get status vehicle))
    err-not-found
  )
)

(define-read-only (get-vehicle-owner (vehicle-id uint))
  (match (get-vehicle vehicle-id)
    vehicle (ok (get owner vehicle))
    err-not-found
  )
)

(define-read-only (is-owner (vehicle-id uint) (caller principal))
  (match (get-vehicle vehicle-id)
    vehicle (ok (is-eq (get owner vehicle) caller))
    err-not-found
  )
)

;; Public Functions
(define-public (register-vehicle
  (vin (string-ascii 17))
  (make (string-ascii 50))
  (model (string-ascii 50))
  (year uint)
  (color (string-ascii 30))
  (mileage uint)
)
  (let
    (
      (new-vehicle-id (+ (var-get vehicle-counter) u1))
      (registration-time stacks-block-height)
    )
    ;; Validations
    (asserts! (is-valid-vin vin) err-invalid-input)
    (asserts! (not (is-vehicle-registered vin)) err-already-registered)
    (asserts! (is-valid-year year) err-invalid-input)
    (asserts! (> (len make) u0) err-invalid-input)
    (asserts! (> (len model) u0) err-invalid-input)

    ;; Store vehicle data
    (map-set vehicles
      { vehicle-id: new-vehicle-id }
      {
        vin: vin,
        make: make,
        model: model,
        year: year,
        color: color,
        owner: tx-sender,
        registration-date: registration-time,
        status: "active",
        mileage: mileage,
        last-updated: registration-time
      }
    )

    ;; Create VIN lookup
    (map-set vehicle-by-vin
      { vin: vin }
      { vehicle-id: new-vehicle-id }
    )

    ;; Track owner's vehicle
    (map-set owner-vehicles
      { owner: tx-sender, vehicle-id: new-vehicle-id }
      { registered: true }
    )

    ;; Update owner vehicle count
    (map-set owner-vehicle-count
      { owner: tx-sender }
      { count: (+ (get count (get-owner-vehicle-count tx-sender)) u1) }
    )

    ;; Increment counter
    (var-set vehicle-counter new-vehicle-id)

    (ok new-vehicle-id)
  )
)

(define-public (update-vehicle-status (vehicle-id uint) (new-status (string-ascii 20)))
  (let
    (
      (vehicle (unwrap! (get-vehicle vehicle-id) err-not-found))
    )
    (asserts! (is-eq (get owner vehicle) tx-sender) err-unauthorized)

    (map-set vehicles
      { vehicle-id: vehicle-id }
      (merge vehicle {
        status: new-status,
        last-updated: stacks-block-height
      })
    )

    (ok true)
  )
)

(define-public (update-vehicle-mileage (vehicle-id uint) (new-mileage uint))
  (let
    (
      (vehicle (unwrap! (get-vehicle vehicle-id) err-not-found))
    )
    (asserts! (is-eq (get owner vehicle) tx-sender) err-unauthorized)
    (asserts! (>= new-mileage (get mileage vehicle)) err-invalid-input)

    (map-set vehicles
      { vehicle-id: vehicle-id }
      (merge vehicle {
        mileage: new-mileage,
        last-updated: stacks-block-height
      })
    )

    (ok true)
  )
)

(define-public (transfer-ownership (vehicle-id uint) (new-owner principal))
  (let
    (
      (vehicle (unwrap! (get-vehicle vehicle-id) err-not-found))
      (current-owner (get owner vehicle))
    )
    (asserts! (is-eq current-owner tx-sender) err-unauthorized)
    (asserts! (not (is-eq new-owner tx-sender)) err-invalid-input)
    (asserts! (is-eq (get status vehicle) "active") err-inactive)

    ;; Update vehicle owner
    (map-set vehicles
      { vehicle-id: vehicle-id }
      (merge vehicle {
        owner: new-owner,
        last-updated: stacks-block-height
      })
    )

    ;; Remove from old owner's vehicles
    (map-delete owner-vehicles { owner: current-owner, vehicle-id: vehicle-id })

    ;; Add to new owner's vehicles
    (map-set owner-vehicles
      { owner: new-owner, vehicle-id: vehicle-id }
      { registered: true }
    )

    ;; Update counts
    (map-set owner-vehicle-count
      { owner: current-owner }
      { count: (- (get count (get-owner-vehicle-count current-owner)) u1) }
    )

    (map-set owner-vehicle-count
      { owner: new-owner }
      { count: (+ (get count (get-owner-vehicle-count new-owner)) u1) }
    )

    (ok true)
  )
)

(define-public (deactivate-vehicle (vehicle-id uint))
  (let
    (
      (vehicle (unwrap! (get-vehicle vehicle-id) err-not-found))
    )
    (asserts! (is-eq (get owner vehicle) tx-sender) err-unauthorized)

    (map-set vehicles
      { vehicle-id: vehicle-id }
      (merge vehicle {
        status: "inactive",
        last-updated: stacks-block-height
      })
    )

    (ok true)
  )
)

(define-public (reactivate-vehicle (vehicle-id uint))
  (let
    (
      (vehicle (unwrap! (get-vehicle vehicle-id) err-not-found))
    )
    (asserts! (is-eq (get owner vehicle) tx-sender) err-unauthorized)
    (asserts! (is-eq (get status vehicle) "inactive") err-invalid-input)

    (map-set vehicles
      { vehicle-id: vehicle-id }
      (merge vehicle {
        status: "active",
        last-updated: stacks-block-height
      })
    )

    (ok true)
  )
)

;; title: vehicle-registry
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

