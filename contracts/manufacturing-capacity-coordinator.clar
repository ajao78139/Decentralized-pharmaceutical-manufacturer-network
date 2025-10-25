;; Manufacturing Capacity Coordinator Contract
;; Coordinates multiple pharmaceutical manufacturers for supply continuity

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-manufacturer (err u103))
(define-constant err-insufficient-capacity (err u104))
(define-constant err-invalid-order (err u105))
(define-constant err-already-allocated (err u106))

;; Data Variables
(define-data-var manufacturer-nonce uint u0)
(define-data-var order-nonce uint u0)
(define-data-var allocation-nonce uint u0)

;; Manufacturer Status
(define-constant status-active u1)
(define-constant status-inactive u2)
(define-constant status-suspended u3)
(define-constant status-maintenance u4)

;; Order Status
(define-constant order-pending u1)
(define-constant order-allocated u2)
(define-constant order-in-production u3)
(define-constant order-completed u4)
(define-constant order-cancelled u5)

;; Manufacturer Types
(define-constant type-primary u1)
(define-constant type-backup u2)
(define-constant type-emergency u3)

;; Priority Levels
(define-constant priority-low u1)
(define-constant priority-medium u2)
(define-constant priority-high u3)
(define-constant priority-critical u4)

;; Data Maps
(define-map manufacturers
    { manufacturer-id: uint }
    {
        facility-name: (string-ascii 100),
        operator: principal,
        manufacturer-type: uint,
        max-capacity-units: uint,
        available-capacity-units: uint,
        status: uint,
        quality-certified: bool,
        gmp-compliant: bool,
        registration-block: uint,
        last-update-block: uint
    }
)

(define-map production-orders
    { order-id: uint }
    {
        product-id: (string-ascii 100),
        requester: principal,
        quantity-units: uint,
        priority: uint,
        deadline-block: uint,
        order-status: uint,
        created-block: uint,
        completed-block: (optional uint)
    }
)

(define-map production-allocations
    { allocation-id: uint }
    {
        order-id: uint,
        manufacturer-id: uint,
        allocated-quantity: uint,
        production-start-block: uint,
        estimated-completion-block: uint,
        actual-completion-block: (optional uint),
        quality-verified: bool
    }
)

(define-map inventory
    { manufacturer-id: uint, product-id: (string-ascii 100) }
    {
        current-stock: uint,
        reserved-stock: uint,
        minimum-stock: uint,
        last-updated-block: uint
    }
)

(define-map backup-triggers
    { trigger-id: uint }
    {
        primary-manufacturer-id: uint,
        backup-manufacturer-ids: (list 10 uint),
        product-id: (string-ascii 100),
        trigger-threshold: uint,
        activated: bool,
        activation-block: (optional uint)
    }
)

(define-map quality-certifications
    { manufacturer-id: uint, cert-id: uint }
    {
        certification-type: (string-ascii 50),
        issuing-authority: (string-ascii 100),
        issued-block: uint,
        expiry-block: uint,
        valid: bool
    }
)

(define-map manufacturer-capabilities
    { manufacturer-id: uint }
    { product-ids: (list 50 (string-ascii 100)) }
)

;; Private Functions
(define-private (is-manufacturer-operator (manufacturer-id uint) (caller principal))
    (match (map-get? manufacturers { manufacturer-id: manufacturer-id })
        manufacturer (is-eq (get operator manufacturer) caller)
        false
    )
)

(define-private (has-sufficient-capacity (manufacturer-id uint) (required-units uint))
    (match (map-get? manufacturers { manufacturer-id: manufacturer-id })
        manufacturer (>= (get available-capacity-units manufacturer) required-units)
        false
    )
)

(define-private (update-available-capacity (manufacturer-id uint) (units-change int))
    (let (
        (manufacturer (unwrap-panic (map-get? manufacturers { manufacturer-id: manufacturer-id })))
        (current-capacity (get available-capacity-units manufacturer))
        (new-capacity (if (< units-change 0)
            (- current-capacity (to-uint (* units-change -1)))
            (+ current-capacity (to-uint units-change))
        ))
    )
        (map-set manufacturers
            { manufacturer-id: manufacturer-id }
            (merge manufacturer { 
                available-capacity-units: new-capacity,
                last-update-block: stacks-block-height
            })
        )
    )
)

;; Public Functions

;; Register a new manufacturer
(define-public (register-manufacturer
    (facility-name (string-ascii 100))
    (manufacturer-type uint)
    (max-capacity-units uint)
    (gmp-compliant bool))
    (let (
        (manufacturer-id (+ (var-get manufacturer-nonce) u1))
    )
        (asserts! (> (len facility-name) u0) err-invalid-manufacturer)
        (asserts! (> max-capacity-units u0) err-invalid-manufacturer)
        (asserts! (<= manufacturer-type type-emergency) err-invalid-manufacturer)
        
        (map-set manufacturers
            { manufacturer-id: manufacturer-id }
            {
                facility-name: facility-name,
                operator: tx-sender,
                manufacturer-type: manufacturer-type,
                max-capacity-units: max-capacity-units,
                available-capacity-units: max-capacity-units,
                status: status-active,
                quality-certified: false,
                gmp-compliant: gmp-compliant,
                registration-block: stacks-block-height,
                last-update-block: stacks-block-height
            }
        )
        
        (var-set manufacturer-nonce manufacturer-id)
        (ok manufacturer-id)
    )
)

;; Update manufacturer capacity
(define-public (update-capacity (manufacturer-id uint) (new-available-capacity uint))
    (let (
        (manufacturer (unwrap! (map-get? manufacturers { manufacturer-id: manufacturer-id }) err-not-found))
    )
        (asserts! (is-manufacturer-operator manufacturer-id tx-sender) err-unauthorized)
        (asserts! (<= new-available-capacity (get max-capacity-units manufacturer)) err-insufficient-capacity)
        
        (map-set manufacturers
            { manufacturer-id: manufacturer-id }
            (merge manufacturer { 
                available-capacity-units: new-available-capacity,
                last-update-block: stacks-block-height
            })
        )
        (ok true)
    )
)

;; Create production order
(define-public (create-production-order
    (product-id (string-ascii 100))
    (quantity-units uint)
    (priority uint)
    (deadline-block uint))
    (let (
        (order-id (+ (var-get order-nonce) u1))
    )
        (asserts! (> quantity-units u0) err-invalid-order)
        (asserts! (<= priority priority-critical) err-invalid-order)
        (asserts! (> deadline-block stacks-block-height) err-invalid-order)
        
        (map-set production-orders
            { order-id: order-id }
            {
                product-id: product-id,
                requester: tx-sender,
                quantity-units: quantity-units,
                priority: priority,
                deadline-block: deadline-block,
                order-status: order-pending,
                created-block: stacks-block-height,
                completed-block: none
            }
        )
        
        (var-set order-nonce order-id)
        (ok order-id)
    )
)

;; Allocate production to manufacturer
(define-public (allocate-production
    (order-id uint)
    (manufacturer-id uint)
    (allocated-quantity uint)
    (estimated-completion-block uint))
    (let (
        (allocation-id (+ (var-get allocation-nonce) u1))
        (order (unwrap! (map-get? production-orders { order-id: order-id }) err-not-found))
        (manufacturer (unwrap! (map-get? manufacturers { manufacturer-id: manufacturer-id }) err-not-found))
    )
        (asserts! (or (is-eq tx-sender contract-owner)
                     (is-eq tx-sender (get requester order))) err-unauthorized)
        (asserts! (is-eq (get order-status order) order-pending) err-already-allocated)
        (asserts! (has-sufficient-capacity manufacturer-id allocated-quantity) err-insufficient-capacity)
        (asserts! (is-eq (get status manufacturer) status-active) err-invalid-manufacturer)
        
        (map-set production-allocations
            { allocation-id: allocation-id }
            {
                order-id: order-id,
                manufacturer-id: manufacturer-id,
                allocated-quantity: allocated-quantity,
                production-start-block: stacks-block-height,
                estimated-completion-block: estimated-completion-block,
                actual-completion-block: none,
                quality-verified: false
            }
        )
        
        (map-set production-orders
            { order-id: order-id }
            (merge order { order-status: order-allocated })
        )
        
        (update-available-capacity manufacturer-id (* -1 (to-int allocated-quantity)))
        (var-set allocation-nonce allocation-id)
        (ok allocation-id)
    )
)

;; Update inventory
(define-public (update-inventory
    (manufacturer-id uint)
    (product-id (string-ascii 100))
    (current-stock uint)
    (reserved-stock uint)
    (minimum-stock uint))
    (let (
        (manufacturer (unwrap! (map-get? manufacturers { manufacturer-id: manufacturer-id }) err-not-found))
    )
        (asserts! (is-manufacturer-operator manufacturer-id tx-sender) err-unauthorized)
        
        (map-set inventory
            { manufacturer-id: manufacturer-id, product-id: product-id }
            {
                current-stock: current-stock,
                reserved-stock: reserved-stock,
                minimum-stock: minimum-stock,
                last-updated-block: stacks-block-height
            }
        )
        (ok true)
    )
)

;; Trigger backup manufacturers
(define-public (trigger-backup
    (trigger-id uint)
    (primary-manufacturer-id uint)
    (backup-manufacturer-ids (list 10 uint))
    (product-id (string-ascii 100))
    (trigger-threshold uint))
    (let (
        (primary (unwrap! (map-get? manufacturers { manufacturer-id: primary-manufacturer-id }) err-not-found))
    )
        (asserts! (or (is-eq tx-sender contract-owner)
                     (is-manufacturer-operator primary-manufacturer-id tx-sender)) err-unauthorized)
        (asserts! (< (get available-capacity-units primary) trigger-threshold) err-insufficient-capacity)
        
        (map-set backup-triggers
            { trigger-id: trigger-id }
            {
                primary-manufacturer-id: primary-manufacturer-id,
                backup-manufacturer-ids: backup-manufacturer-ids,
                product-id: product-id,
                trigger-threshold: trigger-threshold,
                activated: true,
                activation-block: (some stacks-block-height)
            }
        )
        (ok true)
    )
)

;; Verify quality
(define-public (verify-quality (allocation-id uint) (verified bool))
    (let (
        (allocation (unwrap! (map-get? production-allocations { allocation-id: allocation-id }) err-not-found))
        (manufacturer (unwrap! (map-get? manufacturers { manufacturer-id: (get manufacturer-id allocation) }) err-not-found))
    )
        (asserts! (or (is-eq tx-sender contract-owner)
                     (is-manufacturer-operator (get manufacturer-id allocation) tx-sender)) err-unauthorized)
        
        (map-set production-allocations
            { allocation-id: allocation-id }
            (merge allocation { quality-verified: verified })
        )
        (ok true)
    )
)

;; Complete production
(define-public (complete-production (allocation-id uint))
    (let (
        (allocation (unwrap! (map-get? production-allocations { allocation-id: allocation-id }) err-not-found))
        (order (unwrap! (map-get? production-orders { order-id: (get order-id allocation) }) err-not-found))
        (manufacturer-id (get manufacturer-id allocation))
    )
        (asserts! (is-manufacturer-operator manufacturer-id tx-sender) err-unauthorized)
        (asserts! (get quality-verified allocation) err-unauthorized)
        
        (map-set production-allocations
            { allocation-id: allocation-id }
            (merge allocation { actual-completion-block: (some stacks-block-height) })
        )
        
        (map-set production-orders
            { order-id: (get order-id allocation) }
            (merge order { 
                order-status: order-completed,
                completed-block: (some stacks-block-height)
            })
        )
        
        (update-available-capacity manufacturer-id (to-int (get allocated-quantity allocation)))
        (ok true)
    )
)

;; Update manufacturer status
(define-public (update-status (manufacturer-id uint) (new-status uint))
    (let (
        (manufacturer (unwrap! (map-get? manufacturers { manufacturer-id: manufacturer-id }) err-not-found))
    )
        (asserts! (is-manufacturer-operator manufacturer-id tx-sender) err-unauthorized)
        (asserts! (<= new-status status-maintenance) err-invalid-manufacturer)
        
        (map-set manufacturers
            { manufacturer-id: manufacturer-id }
            (merge manufacturer { 
                status: new-status,
                last-update-block: stacks-block-height
            })
        )
        (ok true)
    )
)

;; Read-only Functions

;; Get manufacturer details
(define-read-only (get-manufacturer (manufacturer-id uint))
    (map-get? manufacturers { manufacturer-id: manufacturer-id })
)

;; Get production order
(define-read-only (get-order (order-id uint))
    (map-get? production-orders { order-id: order-id })
)

;; Get allocation
(define-read-only (get-allocation (allocation-id uint))
    (map-get? production-allocations { allocation-id: allocation-id })
)

;; Get inventory
(define-read-only (get-inventory (manufacturer-id uint) (product-id (string-ascii 100)))
    (map-get? inventory { manufacturer-id: manufacturer-id, product-id: product-id })
)

;; Get backup trigger
(define-read-only (get-backup-trigger (trigger-id uint))
    (map-get? backup-triggers { trigger-id: trigger-id })
)

;; Get available capacity
(define-read-only (get-available-capacity (manufacturer-id uint))
    (match (map-get? manufacturers { manufacturer-id: manufacturer-id })
        manufacturer (ok {
            available: (get available-capacity-units manufacturer),
            max: (get max-capacity-units manufacturer),
            utilization: (if (> (get max-capacity-units manufacturer) u0)
                (/ (* (- (get max-capacity-units manufacturer) 
                        (get available-capacity-units manufacturer)) u100)
                   (get max-capacity-units manufacturer))
                u0
            )
        })
        err-not-found
    )
)

;; Get manufacturer status
(define-read-only (get-manufacturer-status (manufacturer-id uint))
    (match (map-get? manufacturers { manufacturer-id: manufacturer-id })
        manufacturer (ok {
            status: (get status manufacturer),
            active: (is-eq (get status manufacturer) status-active),
            quality-certified: (get quality-certified manufacturer),
            gmp-compliant: (get gmp-compliant manufacturer)
        })
        err-not-found
    )
)

;; title: manufacturing-capacity-coordinator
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

