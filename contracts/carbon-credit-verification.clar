;; Carbon Credit Verification Smart Contract
;; Automated verification and tokenization of carbon offset projects

;; Constants for error handling
(define-constant ERR-NOT-AUTHORIZED (err u401))
(define-constant ERR-PROJECT-NOT-FOUND (err u404))
(define-constant ERR-INVALID-PROJECT (err u400))
(define-constant ERR-ALREADY-VERIFIED (err u409))
(define-constant ERR-NOT-VERIFIED (err u403))
(define-constant ERR-INSUFFICIENT-CREDITS (err u402))
(define-constant ERR-INVALID-AMOUNT (err u405))
(define-constant ERR-PROJECT-ALREADY-EXISTS (err u410))

;; Contract deployer (admin)
(define-constant contract-owner tx-sender)

;; Data variables
(define-data-var next-project-id uint u1)
(define-data-var total-verified-credits uint u0)
(define-data-var total-retired-credits uint u0)

;; Project status enumeration
(define-constant STATUS-PENDING u0)
(define-constant STATUS-UNDER-REVIEW u1)
(define-constant STATUS-VERIFIED u2)
(define-constant STATUS-REJECTED u3)
(define-constant STATUS-SUSPENDED u4)

;; Project types
(define-constant TYPE-REFORESTATION u1)
(define-constant TYPE-RENEWABLE-ENERGY u2)
(define-constant TYPE-CONSERVATION u3)
(define-constant TYPE-AGRICULTURE u4)
(define-constant TYPE-DIRECT-AIR-CAPTURE u5)

;; Data structures
(define-map projects
    uint
    {
        owner: principal,
        name: (string-ascii 100),
        description: (string-ascii 500),
        project-type: uint,
        location: (string-ascii 100),
        methodology: (string-ascii 200),
        estimated-credits: uint,
        verified-credits: uint,
        retired-credits: uint,
        status: uint,
        verifier: (optional principal),
        created-at: uint,
        verified-at: (optional uint),
        vintage-year: uint,
        monitoring-report: (string-ascii 200)
    }
)

;; Credit balances for each project owner
(define-map credit-balances principal uint)

;; Authorized verifiers
(define-map authorized-verifiers principal bool)

;; Project credits issued per project
(define-map project-credits uint uint)

;; Retirement records
(define-map retirement-records
    uint
    {
        project-id: uint,
        amount: uint,
        retired-by: principal,
        retirement-reason: (string-ascii 200),
        retired-at: uint
    }
)

(define-data-var next-retirement-id uint u1)

;; Read-only functions

;; Get project details
(define-read-only (get-project (project-id uint))
    (map-get? projects project-id)
)

;; Get credit balance for a principal
(define-read-only (get-credit-balance (account principal))
    (default-to u0 (map-get? credit-balances account))
)

;; Check if verifier is authorized
(define-read-only (is-authorized-verifier (verifier principal))
    (default-to false (map-get? authorized-verifiers verifier))
)

;; Get total verified credits
(define-read-only (get-total-verified-credits)
    (var-get total-verified-credits)
)

;; Get total retired credits
(define-read-only (get-total-retired-credits)
    (var-get total-retired-credits)
)

;; Get project credits issued
(define-read-only (get-project-credits (project-id uint))
    (default-to u0 (map-get? project-credits project-id))
)

;; Get retirement record
(define-read-only (get-retirement-record (retirement-id uint))
    (map-get? retirement-records retirement-id)
)

;; Public functions

;; Register a new carbon offset project
(define-public (register-project
    (name (string-ascii 100))
    (description (string-ascii 500))
    (project-type uint)
    (location (string-ascii 100))
    (methodology (string-ascii 200))
    (estimated-credits uint)
    (vintage-year uint)
    (monitoring-report (string-ascii 200))
)
    (let
        (
            (project-id (var-get next-project-id))
        )
        (asserts! (> (len name) u0) ERR-INVALID-PROJECT)
        (asserts! (> estimated-credits u0) ERR-INVALID-AMOUNT)
        (asserts! (and (>= project-type u1) (<= project-type u5)) ERR-INVALID-PROJECT)
        (asserts! (>= vintage-year u2020) ERR-INVALID-PROJECT)
        
        (map-set projects project-id
            {
                owner: tx-sender,
                name: name,
                description: description,
                project-type: project-type,
                location: location,
                methodology: methodology,
                estimated-credits: estimated-credits,
                verified-credits: u0,
                retired-credits: u0,
                status: STATUS-PENDING,
                verifier: none,
                created-at: stacks-block-height,
                verified-at: none,
                vintage-year: vintage-year,
                monitoring-report: monitoring-report
            }
        )
        
        (var-set next-project-id (+ project-id u1))
        (ok project-id)
    )
)

;; Update project status (admin or verifier only)
(define-public (update-project-status (project-id uint) (new-status uint))
    (let
        (
            (project (unwrap! (map-get? projects project-id) ERR-PROJECT-NOT-FOUND))
        )
        (asserts! (or (is-eq tx-sender contract-owner) 
                     (is-authorized-verifier tx-sender)) ERR-NOT-AUTHORIZED)
        (asserts! (<= new-status u4) ERR-INVALID-PROJECT)
        
        (map-set projects project-id
            (merge project { status: new-status })
        )
        (ok true)
    )
)

;; Verify project and issue credits (authorized verifier only)
(define-public (verify-project (project-id uint) (verified-amount uint))
    (let
        (
            (project (unwrap! (map-get? projects project-id) ERR-PROJECT-NOT-FOUND))
            (current-balance (get-credit-balance (get owner project)))
        )
        (asserts! (is-authorized-verifier tx-sender) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get status project) STATUS-UNDER-REVIEW) ERR-INVALID-PROJECT)
        (asserts! (> verified-amount u0) ERR-INVALID-AMOUNT)
        (asserts! (<= verified-amount (get estimated-credits project)) ERR-INVALID-AMOUNT)
        
        ;; Update project with verified information
        (map-set projects project-id
            (merge project {
                verified-credits: verified-amount,
                status: STATUS-VERIFIED,
                verifier: (some tx-sender),
                verified-at: (some stacks-block-height)
            })
        )
        
        ;; Issue credits to project owner
        (map-set credit-balances (get owner project) (+ current-balance verified-amount))
        (map-set project-credits project-id verified-amount)
        
        ;; Update total verified credits
        (var-set total-verified-credits (+ (var-get total-verified-credits) verified-amount))
        
        (ok verified-amount)
    )
)

;; Transfer credits between accounts
(define-public (transfer-credits (recipient principal) (amount uint))
    (let
        (
            (sender-balance (get-credit-balance tx-sender))
            (recipient-balance (get-credit-balance recipient))
        )
        (asserts! (> amount u0) ERR-INVALID-AMOUNT)
        (asserts! (>= sender-balance amount) ERR-INSUFFICIENT-CREDITS)
        
        (map-set credit-balances tx-sender (- sender-balance amount))
        (map-set credit-balances recipient (+ recipient-balance amount))
        
        (ok true)
    )
)

;; Retire credits (remove from circulation)
(define-public (retire-credits 
    (project-id uint) 
    (amount uint) 
    (retirement-reason (string-ascii 200))
)
    (let
        (
            (project (unwrap! (map-get? projects project-id) ERR-PROJECT-NOT-FOUND))
            (sender-balance (get-credit-balance tx-sender))
            (retirement-id (var-get next-retirement-id))
        )
        (asserts! (> amount u0) ERR-INVALID-AMOUNT)
        (asserts! (>= sender-balance amount) ERR-INSUFFICIENT-CREDITS)
        (asserts! (is-eq (get status project) STATUS-VERIFIED) ERR-NOT-VERIFIED)
        
        ;; Deduct credits from sender
        (map-set credit-balances tx-sender (- sender-balance amount))
        
        ;; Update project retired credits
        (map-set projects project-id
            (merge project {
                retired-credits: (+ (get retired-credits project) amount)
            })
        )
        
        ;; Record retirement
        (map-set retirement-records retirement-id
            {
                project-id: project-id,
                amount: amount,
                retired-by: tx-sender,
                retirement-reason: retirement-reason,
                retired-at: stacks-block-height
            }
        )
        
        ;; Update totals
        (var-set total-retired-credits (+ (var-get total-retired-credits) amount))
        (var-set next-retirement-id (+ retirement-id u1))
        
        (ok retirement-id)
    )
)

;; Admin functions

;; Add authorized verifier (admin only)
(define-public (add-verifier (verifier principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) ERR-NOT-AUTHORIZED)
        (map-set authorized-verifiers verifier true)
        (ok true)
    )
)

;; Remove verifier authorization (admin only)
(define-public (remove-verifier (verifier principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) ERR-NOT-AUTHORIZED)
        (map-delete authorized-verifiers verifier)
        (ok true)
    )
)

;; Update project under review (admin only)
(define-public (set-project-under-review (project-id uint))
    (let
        (
            (project (unwrap! (map-get? projects project-id) ERR-PROJECT-NOT-FOUND))
        )
        (asserts! (is-eq tx-sender contract-owner) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get status project) STATUS-PENDING) ERR-INVALID-PROJECT)
        
        (map-set projects project-id
            (merge project { status: STATUS-UNDER-REVIEW })
        )
        (ok true)
    )
)

;; Reject project (admin only)
(define-public (reject-project (project-id uint))
    (let
        (
            (project (unwrap! (map-get? projects project-id) ERR-PROJECT-NOT-FOUND))
        )
        (asserts! (is-eq tx-sender contract-owner) ERR-NOT-AUTHORIZED)
        (asserts! (or (is-eq (get status project) STATUS-PENDING) 
                     (is-eq (get status project) STATUS-UNDER-REVIEW)) ERR-INVALID-PROJECT)
        
        (map-set projects project-id
            (merge project { status: STATUS-REJECTED })
        )
        (ok true)
    )
)

;; title: carbon-credit-verification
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

