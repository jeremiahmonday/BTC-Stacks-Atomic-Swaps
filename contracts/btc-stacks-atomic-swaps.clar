(define-constant ERR_UNAUTHORIZED (err u401))
(define-constant ERR_INVALID_SWAP (err u402))
(define-constant ERR_SWAP_NOT_FOUND (err u403))
(define-constant ERR_SWAP_EXPIRED (err u404))
(define-constant ERR_SWAP_ALREADY_COMPLETED (err u405))
(define-constant ERR_INVALID_BTC_TX (err u406))
(define-constant ERR_INSUFFICIENT_AMOUNT (err u407))
(define-constant ERR_INVALID_HASH (err u408))
(define-constant ERR_INVALID_PARTIAL_AMOUNT (err u409))
(define-constant ERR_PARTIAL_OVERFLOW (err u410))

(define-constant SWAP_TIMEOUT_BLOCKS u144)
(define-constant MIN_SWAP_AMOUNT u1000000)
(define-constant MAX_PARTIAL_SWAPS u10)

(define-map swaps
    { swap-id: uint }
    {
        initiator: principal,
        responder: (optional principal),
        stx-amount: uint,
        btc-amount: uint,
        hash-lock: (buff 32),
        btc-tx-id: (optional (buff 32)),
        status: (string-ascii 20),
        expiry-height: uint,
        created-at: uint
    }
)

(define-map swap-secrets
    { swap-id: uint }
    { secret: (buff 32) }
)

(define-map partial-swaps
    { parent-swap-id: uint, partial-index: uint }
    {
        stx-amount: uint,
        btc-amount: uint,
        hash-lock: (buff 32),
        status: (string-ascii 20),
        completed-at: (optional uint)
    }
)

(define-map partial-swap-metadata
    { swap-id: uint }
    {
        total-partials: uint,
        completed-partials: uint,
        is-partial-swap: bool
    }
)

(define-data-var next-swap-id uint u1)

(define-map swap-board-by-status
    { status: (string-ascii 20), index: uint }
    { swap-id: uint }
)

(define-map status-counters
    { status: (string-ascii 20) }
    { count: uint }
)

(define-private (increment-status-counter (status (string-ascii 20)))
    (let (
        (current-count (default-to u0 (get count (map-get? status-counters { status: status }))))
    )
        (map-set status-counters { status: status } { count: (+ current-count u1) })
        (map-set swap-board-by-status 
            { status: status, index: current-count }
            { swap-id: (- (var-get next-swap-id) u1) }
        )
    )
)

(define-public (create-swap (btc-amount uint) (stx-amount uint) (hash-lock (buff 32)) (responder (optional principal)))
    (let (
        (swap-id (var-get next-swap-id))
        (expiry-height (+ stacks-block-height SWAP_TIMEOUT_BLOCKS))
    )
        (asserts! (>= stx-amount MIN_SWAP_AMOUNT) ERR_INSUFFICIENT_AMOUNT)
        (asserts! (> btc-amount u0) ERR_INSUFFICIENT_AMOUNT)
        (asserts! (is-eq (len hash-lock) u32) ERR_INVALID_HASH)
        (try! (stx-transfer? stx-amount tx-sender (as-contract tx-sender)))
        (map-set swaps
            { swap-id: swap-id }
            {
                initiator: tx-sender,
                responder: responder,
                stx-amount: stx-amount,
                btc-amount: btc-amount,
                hash-lock: hash-lock,
                btc-tx-id: none,
                status: "pending",
                expiry-height: expiry-height,
                created-at: stacks-block-height
            }
        )
        (var-set next-swap-id (+ swap-id u1))
        (increment-status-counter "pending")
        (ok swap-id)
    )
)

(define-public (accept-swap (swap-id uint))
    (let (
        (swap-data (unwrap! (map-get? swaps { swap-id: swap-id }) ERR_SWAP_NOT_FOUND))
    )
        (asserts! (is-eq (get status swap-data) "pending") ERR_INVALID_SWAP)
        (asserts! (< stacks-block-height (get expiry-height swap-data)) ERR_SWAP_EXPIRED)
        (match (get responder swap-data)
            specified-responder 
                (asserts! (is-eq tx-sender specified-responder) ERR_UNAUTHORIZED)
            (asserts! true ERR_UNAUTHORIZED)
        )
        (map-set swaps
            { swap-id: swap-id }
            (merge swap-data { status: "accepted", responder: (some tx-sender) })
        )
        (ok true)
    )
)

(define-public (submit-btc-proof (swap-id uint) (btc-tx-id (buff 32)) (secret (buff 32)))
    (let (
        (swap-data (unwrap! (map-get? swaps { swap-id: swap-id }) ERR_SWAP_NOT_FOUND))
        (expected-hash (get hash-lock swap-data))
        (actual-hash (sha256 secret))
    )
        (asserts! (is-eq (get status swap-data) "accepted") ERR_INVALID_SWAP)
        (asserts! (< stacks-block-height (get expiry-height swap-data)) ERR_SWAP_EXPIRED)
        (asserts! (is-eq tx-sender (unwrap! (get responder swap-data) ERR_UNAUTHORIZED)) ERR_UNAUTHORIZED)
        (asserts! (is-eq actual-hash expected-hash) ERR_INVALID_HASH)
        (asserts! (is-eq (len btc-tx-id) u32) ERR_INVALID_BTC_TX)
        (map-set swaps
            { swap-id: swap-id }
            (merge swap-data { 
                status: "btc-submitted", 
                btc-tx-id: (some btc-tx-id)
            })
        )
        (map-set swap-secrets { swap-id: swap-id } { secret: secret })
        (ok true)
    )
)

(define-public (complete-swap (swap-id uint))
    (let (
        (swap-data (unwrap! (map-get? swaps { swap-id: swap-id }) ERR_SWAP_NOT_FOUND))
        (responder (unwrap! (get responder swap-data) ERR_UNAUTHORIZED))
    )
        (asserts! (is-eq (get status swap-data) "btc-submitted") ERR_INVALID_SWAP)
        (asserts! (< stacks-block-height (get expiry-height swap-data)) ERR_SWAP_EXPIRED)
        (asserts! (is-eq tx-sender (get initiator swap-data)) ERR_UNAUTHORIZED)
        (try! (as-contract (stx-transfer? (get stx-amount swap-data) tx-sender responder)))
        (map-set swaps
            { swap-id: swap-id }
            (merge swap-data { status: "completed" })
        )
        (ok true)
    )
)

(define-public (refund-swap (swap-id uint))
    (let (
        (swap-data (unwrap! (map-get? swaps { swap-id: swap-id }) ERR_SWAP_NOT_FOUND))
        (initiator (get initiator swap-data))
    )
        (asserts! (>= stacks-block-height (get expiry-height swap-data)) ERR_SWAP_EXPIRED)
        (asserts! (not (is-eq (get status swap-data) "completed")) ERR_SWAP_ALREADY_COMPLETED)
        (asserts! (is-eq tx-sender initiator) ERR_UNAUTHORIZED)
        (try! (as-contract (stx-transfer? (get stx-amount swap-data) tx-sender initiator)))
        (map-set swaps
            { swap-id: swap-id }
            (merge swap-data { status: "refunded" })
        )
        (ok true)
    )
)

(define-public (cancel-swap (swap-id uint))
    (let (
        (swap-data (unwrap! (map-get? swaps { swap-id: swap-id }) ERR_SWAP_NOT_FOUND))
        (initiator (get initiator swap-data))
    )
        (asserts! (is-eq (get status swap-data) "pending") ERR_INVALID_SWAP)
        (asserts! (is-eq tx-sender initiator) ERR_UNAUTHORIZED)
        (try! (as-contract (stx-transfer? (get stx-amount swap-data) tx-sender initiator)))
        (map-set swaps
            { swap-id: swap-id }
            (merge swap-data { status: "cancelled" })
        )
        (ok true)
    )
)

(define-read-only (get-swap (swap-id uint))
    (map-get? swaps { swap-id: swap-id })
)

(define-read-only (get-swap-secret (swap-id uint))
    (map-get? swap-secrets { swap-id: swap-id })
)

(define-read-only (get-next-swap-id)
    (var-get next-swap-id)
)

(define-read-only (is-swap-expired (swap-id uint))
    (match (map-get? swaps { swap-id: swap-id })
        swap-data (>= stacks-block-height (get expiry-height swap-data))
        false
    )
)

(define-read-only (verify-hash-lock (secret (buff 32)) (hash-lock (buff 32)))
    (is-eq (sha256 secret) hash-lock)
)

(define-read-only (get-swap-status (swap-id uint))
    (match (map-get? swaps { swap-id: swap-id })
        swap-data (some (get status swap-data))
        none
    )
)

(define-read-only (get-swaps-by-status (status (string-ascii 20)) (limit uint))
    (let (
        (total-count (default-to u0 (get count (map-get? status-counters { status: status }))))
        (max-items (if (> limit total-count) total-count limit))
    )
        (map get-swap-from-board 
            (list-indices max-items status)
        )
    )
)

(define-private (list-indices (count uint) (status (string-ascii 20)))
    (if (is-eq count u0)
        (list)
        (if (is-eq count u1)
            (list u0)
            (if (is-eq count u2)
                (list u0 u1)
                (if (is-eq count u3)
                    (list u0 u1 u2)
                    (if (is-eq count u4)
                        (list u0 u1 u2 u3)
                        (if (is-eq count u5)
                            (list u0 u1 u2 u3 u4)
                            (if (is-eq count u6)
                                (list u0 u1 u2 u3 u4 u5)
                                (if (is-eq count u7)
                                    (list u0 u1 u2 u3 u4 u5 u6)
                                    (if (is-eq count u8)
                                        (list u0 u1 u2 u3 u4 u5 u6 u7)
                                        (if (is-eq count u9)
                                            (list u0 u1 u2 u3 u4 u5 u6 u7 u8)
                                            (list u0 u1 u2 u3 u4 u5 u6 u7 u8 u9)
                                        )
                                    )
                                )
                            )
                        )
                    )
                )
            )
        )
    )
)

(define-private (get-swap-from-board (index uint))
    none
)

(define-read-only (get-status-count (status (string-ascii 20)))
    (default-to u0 (get count (map-get? status-counters { status: status })))
)

(define-read-only (get-all-pending-swaps (limit uint))
    (get-swaps-by-status "pending" limit)
)

(define-read-only (get-all-accepted-swaps (limit uint))
    (get-swaps-by-status "accepted" limit)
)

(define-public (create-partial-swap (btc-amount uint) (stx-amount uint) (num-partials uint) (hash-locks (list 10 (buff 32))) (responder (optional principal)))
    (let (
        (swap-id (var-get next-swap-id))
        (expiry-height (+ stacks-block-height SWAP_TIMEOUT_BLOCKS))
        (partial-stx (/ stx-amount num-partials))
        (partial-btc (/ btc-amount num-partials))
    )
        (asserts! (>= stx-amount MIN_SWAP_AMOUNT) ERR_INSUFFICIENT_AMOUNT)
        (asserts! (> btc-amount u0) ERR_INSUFFICIENT_AMOUNT)
        (asserts! (and (> num-partials u0) (<= num-partials MAX_PARTIAL_SWAPS)) ERR_INVALID_PARTIAL_AMOUNT)
        (asserts! (is-eq (len hash-locks) num-partials) ERR_INVALID_HASH)
        (asserts! (> partial-stx u0) ERR_INVALID_PARTIAL_AMOUNT)
        (asserts! (> partial-btc u0) ERR_INVALID_PARTIAL_AMOUNT)
        (try! (stx-transfer? stx-amount tx-sender (as-contract tx-sender)))
        (map-set swaps
            { swap-id: swap-id }
            {
                initiator: tx-sender,
                responder: responder,
                stx-amount: stx-amount,
                btc-amount: btc-amount,
                hash-lock: 0x0000000000000000000000000000000000000000000000000000000000000000,
                btc-tx-id: none,
                status: "pending",
                expiry-height: expiry-height,
                created-at: stacks-block-height
            }
        )
        (map-set partial-swap-metadata
            { swap-id: swap-id }
            { 
                total-partials: num-partials,
                completed-partials: u0,
                is-partial-swap: true
            }
        )
        (try! (create-partial-entries swap-id num-partials partial-stx partial-btc hash-locks))
        (var-set next-swap-id (+ swap-id u1))
        (increment-status-counter "pending")
        (ok swap-id)
    )
)

(define-private (create-partial-entries (swap-id uint) (num-partials uint) (partial-stx uint) (partial-btc uint) (hash-locks (list 10 (buff 32))))
    (begin
        (try! (create-partial-entry-at-index swap-id u0 partial-stx partial-btc hash-locks num-partials))
        (if (> num-partials u1)
            (try! (create-partial-entry-at-index swap-id u1 partial-stx partial-btc hash-locks num-partials))
            true
        )
        (if (> num-partials u2)
            (try! (create-partial-entry-at-index swap-id u2 partial-stx partial-btc hash-locks num-partials))
            true
        )
        (if (> num-partials u3)
            (try! (create-partial-entry-at-index swap-id u3 partial-stx partial-btc hash-locks num-partials))
            true
        )
        (if (> num-partials u4)
            (try! (create-partial-entry-at-index swap-id u4 partial-stx partial-btc hash-locks num-partials))
            true
        )
        (if (> num-partials u5)
            (try! (create-partial-entry-at-index swap-id u5 partial-stx partial-btc hash-locks num-partials))
            true
        )
        (if (> num-partials u6)
            (try! (create-partial-entry-at-index swap-id u6 partial-stx partial-btc hash-locks num-partials))
            true
        )
        (if (> num-partials u7)
            (try! (create-partial-entry-at-index swap-id u7 partial-stx partial-btc hash-locks num-partials))
            true
        )
        (if (> num-partials u8)
            (try! (create-partial-entry-at-index swap-id u8 partial-stx partial-btc hash-locks num-partials))
            true
        )
        (if (> num-partials u9)
            (try! (create-partial-entry-at-index swap-id u9 partial-stx partial-btc hash-locks num-partials))
            true
        )
        (ok true)
    )
)

(define-private (create-partial-entry-at-index (swap-id uint) (index uint) (partial-stx uint) (partial-btc uint) (hash-locks (list 10 (buff 32))) (num-partials uint))
    (let (
        (hash-lock (unwrap! (element-at hash-locks index) ERR_INVALID_HASH))
    )
        (asserts! (is-eq (len hash-lock) u32) ERR_INVALID_HASH)
        (map-set partial-swaps
            { parent-swap-id: swap-id, partial-index: index }
            {
                stx-amount: partial-stx,
                btc-amount: partial-btc,
                hash-lock: hash-lock,
                status: "pending",
                completed-at: none
            }
        )
        (ok true)
    )
)

(define-public (complete-partial (swap-id uint) (partial-index uint) (btc-tx-id (buff 32)) (secret (buff 32)))
    (let (
        (swap-data (unwrap! (map-get? swaps { swap-id: swap-id }) ERR_SWAP_NOT_FOUND))
        (partial-data (unwrap! (map-get? partial-swaps { parent-swap-id: swap-id, partial-index: partial-index }) ERR_SWAP_NOT_FOUND))
        (metadata (unwrap! (map-get? partial-swap-metadata { swap-id: swap-id }) ERR_SWAP_NOT_FOUND))
        (responder (unwrap! (get responder swap-data) ERR_UNAUTHORIZED))
        (expected-hash (get hash-lock partial-data))
        (actual-hash (sha256 secret))
    )
        (asserts! (get is-partial-swap metadata) ERR_INVALID_SWAP)
        (asserts! (is-eq (get status partial-data) "pending") ERR_INVALID_SWAP)
        (asserts! (< stacks-block-height (get expiry-height swap-data)) ERR_SWAP_EXPIRED)
        (asserts! (is-eq tx-sender responder) ERR_UNAUTHORIZED)
        (asserts! (is-eq actual-hash expected-hash) ERR_INVALID_HASH)
        (asserts! (is-eq (len btc-tx-id) u32) ERR_INVALID_BTC_TX)
        (try! (as-contract (stx-transfer? (get stx-amount partial-data) tx-sender responder)))
        (map-set partial-swaps
            { parent-swap-id: swap-id, partial-index: partial-index }
            (merge partial-data { 
                status: "completed",
                completed-at: (some stacks-block-height)
            })
        )
        (let (
            (new-completed (+ (get completed-partials metadata) u1))
        )
            (map-set partial-swap-metadata
                { swap-id: swap-id }
                (merge metadata { completed-partials: new-completed })
            )
            (if (is-eq new-completed (get total-partials metadata))
                (map-set swaps
                    { swap-id: swap-id }
                    (merge swap-data { status: "completed" })
                )
                true
            )
        )
        (ok true)
    )
)

(define-read-only (get-partial-swap (swap-id uint) (partial-index uint))
    (map-get? partial-swaps { parent-swap-id: swap-id, partial-index: partial-index })
)

(define-read-only (get-partial-metadata (swap-id uint))
    (map-get? partial-swap-metadata { swap-id: swap-id })
)

(define-read-only (is-partial-swap (swap-id uint))
    (match (map-get? partial-swap-metadata { swap-id: swap-id })
        metadata (get is-partial-swap metadata)
        false
    )
)

(define-read-only (get-partial-progress (swap-id uint))
    (match (map-get? partial-swap-metadata { swap-id: swap-id })
        metadata 
            (ok {
                completed: (get completed-partials metadata),
                total: (get total-partials metadata),
                percentage: (/ (* (get completed-partials metadata) u100) (get total-partials metadata))
            })
        ERR_SWAP_NOT_FOUND
    )
)
