;; Offset Trading System Smart Contract
;; Secure trading platform for verified carbon credits with transparency tracking

;; Constants for error handling
(define-constant ERR-NOT-AUTHORIZED (err u401))
(define-constant ERR-ORDER-NOT-FOUND (err u404))
(define-constant ERR-INVALID-AMOUNT (err u400))
(define-constant ERR-INSUFFICIENT-BALANCE (err u402))
(define-constant ERR-INSUFFICIENT-CREDITS (err u403))
(define-constant ERR-ORDER-ALREADY-EXISTS (err u409))
(define-constant ERR-CANNOT-MATCH-OWN-ORDER (err u405))
(define-constant ERR-INVALID-PRICE (err u406))
(define-constant ERR-ORDER-INACTIVE (err u407))
(define-constant ERR-MARKET-CLOSED (err u408))

;; Contract owner
(define-constant contract-owner tx-sender)

;; Data variables
(define-data-var next-order-id uint u1)
(define-data-var next-trade-id uint u1)
(define-data-var trading-fee-rate uint u250) ;; 2.5% (250 basis points)
(define-data-var is-market-open bool true)
(define-data-var total-trading-volume uint u0)
(define-data-var total-fees-collected uint u0)

;; Order types
(define-constant ORDER-TYPE-BUY u1)
(define-constant ORDER-TYPE-SELL u2)

;; Order status
(define-constant ORDER-STATUS-ACTIVE u1)
(define-constant ORDER-STATUS-FILLED u2)
(define-constant ORDER-STATUS-CANCELLED u3)
(define-constant ORDER-STATUS-PARTIALLY-FILLED u4)

;; Data structures

;; Market orders
(define-map orders
    uint
    {
        trader: principal,
        order-type: uint,
        credit-amount: uint,
        price-per-credit: uint,
        total-value: uint,
        filled-amount: uint,
        remaining-amount: uint,
        status: uint,
        created-at: uint,
        expires-at: (optional uint),
        project-id: (optional uint)
    }
)

;; Trading pairs and market data
(define-map trading-pairs
    uint  ;; project-id
    {
        is-active: bool,
        last-price: uint,
        daily-volume: uint,
        total-volume: uint,
        price-change-24h: int,
        highest-bid: uint,
        lowest-ask: uint
    }
)

;; Trade history
(define-map trades
    uint
    {
        buyer: principal,
        seller: principal,
        buy-order-id: uint,
        sell-order-id: uint,
        project-id: uint,
        amount: uint,
        price-per-credit: uint,
        total-value: uint,
        trading-fee: uint,
        executed-at: uint
    }
)

;; User balances (STX for trading)
(define-map user-balances principal uint)

;; Escrow for active orders
(define-map order-escrow uint uint)

;; User trading statistics
(define-map user-stats
    principal
    {
        total-trades: uint,
        total-volume: uint,
        total-fees-paid: uint,
        reputation-score: uint
    }
)

;; Order book (buy orders sorted by highest price first)
(define-map buy-order-book uint (list 100 uint))

;; Order book (sell orders sorted by lowest price first)
(define-map sell-order-book uint (list 100 uint))

;; Read-only functions

;; Get order details
(define-read-only (get-order (order-id uint))
    (map-get? orders order-id)
)

;; Get trade details
(define-read-only (get-trade (trade-id uint))
    (map-get? trades trade-id)
)

;; Get trading pair info
(define-read-only (get-trading-pair (project-id uint))
    (map-get? trading-pairs project-id)
)

;; Get user balance
(define-read-only (get-user-balance (user principal))
    (default-to u0 (map-get? user-balances user))
)

;; Get user statistics
(define-read-only (get-user-stats (user principal))
    (map-get? user-stats user)
)

;; Get order escrow amount
(define-read-only (get-order-escrow (order-id uint))
    (default-to u0 (map-get? order-escrow order-id))
)

;; Get current trading fee rate
(define-read-only (get-trading-fee-rate)
    (var-get trading-fee-rate)
)

;; Check if market is open
(define-read-only (get-market-status)
    (var-get is-market-open)
)

;; Get total trading volume
(define-read-only (get-total-trading-volume)
    (var-get total-trading-volume)
)

;; Get total fees collected
(define-read-only (get-total-fees-collected)
    (var-get total-fees-collected)
)

;; Calculate trading fee
(define-read-only (calculate-trading-fee (amount uint))
    (/ (* amount (var-get trading-fee-rate)) u10000)
)

;; Public functions

;; Deposit STX to trading balance
(define-public (deposit (amount uint))
    (let
        (
            (current-balance (get-user-balance tx-sender))
        )
        (asserts! (> amount u0) ERR-INVALID-AMOUNT)
        
        ;; Transfer STX to contract
        (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
        
        ;; Update user balance
        (map-set user-balances tx-sender (+ current-balance amount))
        
        (ok true)
    )
)

;; Withdraw STX from trading balance
(define-public (withdraw (amount uint))
    (let
        (
            (current-balance (get-user-balance tx-sender))
        )
        (asserts! (> amount u0) ERR-INVALID-AMOUNT)
        (asserts! (>= current-balance amount) ERR-INSUFFICIENT-BALANCE)
        
        ;; Update user balance
        (map-set user-balances tx-sender (- current-balance amount))
        
        ;; Transfer STX from contract to user
        (try! (as-contract (stx-transfer? amount tx-sender tx-sender)))
        
        (ok true)
    )
)

;; Create a buy order
(define-public (create-buy-order
    (credit-amount uint)
    (price-per-credit uint)
    (project-id (optional uint))
    (expires-at (optional uint))
)
    (let
        (
            (order-id (var-get next-order-id))
            (total-value (* credit-amount price-per-credit))
            (trading-fee (calculate-trading-fee total-value))
            (total-required (+ total-value trading-fee))
            (user-balance (get-user-balance tx-sender))
        )
        (asserts! (get-market-status) ERR-MARKET-CLOSED)
        (asserts! (> credit-amount u0) ERR-INVALID-AMOUNT)
        (asserts! (> price-per-credit u0) ERR-INVALID-PRICE)
        (asserts! (>= user-balance total-required) ERR-INSUFFICIENT-BALANCE)
        
        ;; Escrow the funds
        (map-set user-balances tx-sender (- user-balance total-required))
        (map-set order-escrow order-id total-required)
        
        ;; Create the order
        (map-set orders order-id
            {
                trader: tx-sender,
                order-type: ORDER-TYPE-BUY,
                credit-amount: credit-amount,
                price-per-credit: price-per-credit,
                total-value: total-value,
                filled-amount: u0,
                remaining-amount: credit-amount,
                status: ORDER-STATUS-ACTIVE,
                created-at: stacks-block-height,
                expires-at: expires-at,
                project-id: project-id
            }
        )
        
        (var-set next-order-id (+ order-id u1))
        
        (ok order-id)
    )
)

;; Create a sell order
(define-public (create-sell-order
    (credit-amount uint)
    (price-per-credit uint)
    (project-id uint)
    (expires-at (optional uint))
)
    (let
        (
            (order-id (var-get next-order-id))
            (total-value (* credit-amount price-per-credit))
        )
        (asserts! (get-market-status) ERR-MARKET-CLOSED)
        (asserts! (> credit-amount u0) ERR-INVALID-AMOUNT)
        (asserts! (> price-per-credit u0) ERR-INVALID-PRICE)
        
        ;; Note: Credit balance check would be done through integration with carbon-credit-verification contract
        ;; For this standalone contract, we assume the user has the credits
        
        ;; Create the order
        (map-set orders order-id
            {
                trader: tx-sender,
                order-type: ORDER-TYPE-SELL,
                credit-amount: credit-amount,
                price-per-credit: price-per-credit,
                total-value: total-value,
                filled-amount: u0,
                remaining-amount: credit-amount,
                status: ORDER-STATUS-ACTIVE,
                created-at: stacks-block-height,
                expires-at: expires-at,
                project-id: (some project-id)
            }
        )
        
        (var-set next-order-id (+ order-id u1))
        
        ;; Update trading pair if it doesn't exist
        (if (is-none (map-get? trading-pairs project-id))
            (map-set trading-pairs project-id
                {
                    is-active: true,
                    last-price: price-per-credit,
                    daily-volume: u0,
                    total-volume: u0,
                    price-change-24h: 0,
                    highest-bid: u0,
                    lowest-ask: price-per-credit
                }
            )
            true
        )
        
        (ok order-id)
    )
)

;; Execute a trade between buy and sell orders
(define-public (execute-trade (buy-order-id uint) (sell-order-id uint) (trade-amount uint))
    (let
        (
            (buy-order (unwrap! (map-get? orders buy-order-id) ERR-ORDER-NOT-FOUND))
            (sell-order (unwrap! (map-get? orders sell-order-id) ERR-ORDER-NOT-FOUND))
            (trade-id (var-get next-trade-id))
            (trade-value (* trade-amount (get price-per-credit sell-order)))
            (trading-fee (calculate-trading-fee trade-value))
            (seller-receives (- trade-value trading-fee))
        )
        (asserts! (get-market-status) ERR-MARKET-CLOSED)
        (asserts! (> trade-amount u0) ERR-INVALID-AMOUNT)
        (asserts! (is-eq (get status buy-order) ORDER-STATUS-ACTIVE) ERR-ORDER-INACTIVE)
        (asserts! (is-eq (get status sell-order) ORDER-STATUS-ACTIVE) ERR-ORDER-INACTIVE)
        (asserts! (not (is-eq (get trader buy-order) (get trader sell-order))) ERR-CANNOT-MATCH-OWN-ORDER)
        (asserts! (<= trade-amount (get remaining-amount buy-order)) ERR-INVALID-AMOUNT)
        (asserts! (<= trade-amount (get remaining-amount sell-order)) ERR-INVALID-AMOUNT)
        (asserts! (>= (get price-per-credit buy-order) (get price-per-credit sell-order)) ERR-INVALID-PRICE)
        
        ;; Execute the trade
        (map-set trades trade-id
            {
                buyer: (get trader buy-order),
                seller: (get trader sell-order),
                buy-order-id: buy-order-id,
                sell-order-id: sell-order-id,
                project-id: (unwrap! (get project-id sell-order) ERR-INVALID-AMOUNT),
                amount: trade-amount,
                price-per-credit: (get price-per-credit sell-order),
                total-value: trade-value,
                trading-fee: trading-fee,
                executed-at: stacks-block-height
            }
        )
        
        ;; Update buy order
        (let ((new-buy-filled (+ (get filled-amount buy-order) trade-amount))
              (new-buy-remaining (- (get remaining-amount buy-order) trade-amount)))
            (map-set orders buy-order-id
                (merge buy-order {
                    filled-amount: new-buy-filled,
                    remaining-amount: new-buy-remaining,
                    status: (if (is-eq new-buy-remaining u0) ORDER-STATUS-FILLED ORDER-STATUS-PARTIALLY-FILLED)
                })
            )
        )
        
        ;; Update sell order
        (let ((new-sell-filled (+ (get filled-amount sell-order) trade-amount))
              (new-sell-remaining (- (get remaining-amount sell-order) trade-amount)))
            (map-set orders sell-order-id
                (merge sell-order {
                    filled-amount: new-sell-filled,
                    remaining-amount: new-sell-remaining,
                    status: (if (is-eq new-sell-remaining u0) ORDER-STATUS-FILLED ORDER-STATUS-PARTIALLY-FILLED)
                })
            )
        )
        
        ;; Transfer funds to seller
        (let ((seller-balance (get-user-balance (get trader sell-order))))
            (map-set user-balances (get trader sell-order) (+ seller-balance seller-receives))
        )
        
        ;; Update statistics
        (var-set total-trading-volume (+ (var-get total-trading-volume) trade-value))
        (var-set total-fees-collected (+ (var-get total-fees-collected) trading-fee))
        (var-set next-trade-id (+ trade-id u1))
        
        ;; Update user statistics
        (update-user-stats (get trader buy-order) trade-value trading-fee)
        (update-user-stats (get trader sell-order) trade-value u0)
        
        (ok trade-id)
    )
)

;; Cancel an active order
(define-public (cancel-order (order-id uint))
    (let
        (
            (order (unwrap! (map-get? orders order-id) ERR-ORDER-NOT-FOUND))
            (escrow-amount (get-order-escrow order-id))
            (user-balance (get-user-balance tx-sender))
        )
        (asserts! (is-eq (get trader order) tx-sender) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get status order) ORDER-STATUS-ACTIVE) ERR-ORDER-INACTIVE)
        
        ;; Update order status
        (map-set orders order-id
            (merge order { status: ORDER-STATUS-CANCELLED })
        )
        
        ;; Return escrowed funds if it's a buy order
        (if (is-eq (get order-type order) ORDER-TYPE-BUY)
            (begin
                (map-set user-balances tx-sender (+ user-balance escrow-amount))
                (map-delete order-escrow order-id)
            )
            true
        )
        
        (ok true)
    )
)

;; Private helper functions

;; Update user trading statistics
(define-private (update-user-stats (user principal) (trade-value uint) (fee-paid uint))
    (let
        (
            (current-stats (default-to 
                { total-trades: u0, total-volume: u0, total-fees-paid: u0, reputation-score: u100 }
                (map-get? user-stats user)
            ))
        )
        (map-set user-stats user
            {
                total-trades: (+ (get total-trades current-stats) u1),
                total-volume: (+ (get total-volume current-stats) trade-value),
                total-fees-paid: (+ (get total-fees-paid current-stats) fee-paid),
                reputation-score: (get reputation-score current-stats) ;; Could be updated based on trading behavior
            }
        )
    )
)

;; Admin functions

;; Set trading fee rate (admin only)
(define-public (set-trading-fee-rate (new-rate uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) ERR-NOT-AUTHORIZED)
        (asserts! (<= new-rate u1000) ERR-INVALID-AMOUNT) ;; Max 10%
        (var-set trading-fee-rate new-rate)
        (ok true)
    )
)

;; Open/close market (admin only)
(define-public (set-market-status (is-open bool))
    (begin
        (asserts! (is-eq tx-sender contract-owner) ERR-NOT-AUTHORIZED)
        (var-set is-market-open is-open)
        (ok true)
    )
)

;; Activate/deactivate trading pair (admin only)
(define-public (set-trading-pair-status (project-id uint) (is-active bool))
    (let
        (
            (trading-pair (unwrap! (map-get? trading-pairs project-id) ERR-ORDER-NOT-FOUND))
        )
        (asserts! (is-eq tx-sender contract-owner) ERR-NOT-AUTHORIZED)
        
        (map-set trading-pairs project-id
            (merge trading-pair { is-active: is-active })
        )
        (ok true)
    )
)

