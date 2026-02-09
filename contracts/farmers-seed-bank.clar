;; Farmers' Emergency Seed Bank
;; A decentralized seed loan platform for farmers with harvest-cycle repayment

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-insufficient-funds (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-loan-not-active (err u105))
(define-constant err-loan-already-repaid (err u106))
(define-constant err-insufficient-collateral (err u107))
(define-constant err-repayment-not-due (err u108))
(define-constant err-loan-defaulted (err u109))
(define-constant err-invalid-params (err u110))
(define-constant err-unauthorized (err u111))
(define-constant err-no-collateral (err u112))
(define-constant err-transfer-failed (err u113))

;; Loan status constants
(define-constant status-pending u1)
(define-constant status-active u2)
(define-constant status-repaid u3)
(define-constant status-defaulted u4)

;; Data Variables
(define-data-var bank-treasury uint u0)
(define-data-var total-loans-issued uint u0)
(define-data-var total-loans-repaid uint u0)
(define-data-var total-loans-defaulted uint u0)
(define-data-var loan-counter uint u0)
(define-data-var min-collateral-ratio uint u150) ;; 150% collateralization
(define-data-var base-interest-rate uint u5) ;; 5% annual interest
(define-data-var max-loan-amount uint u1000000000) ;; 1000 STX max
(define-data-var min-loan-amount uint u10000000) ;; 10 STX min
(define-data-var harvest-grace-period uint u144) ;; blocks (~1 day)

;; Data Maps
(define-map loans
  { loan-id: uint }
  {
    borrower: principal,
    amount: uint,
    collateral: uint,
    interest-rate: uint,
    harvest-cycle-blocks: uint,
    repayment-due-block: uint,
    amount-repaid: uint,
    status: uint,
    created-at-block: uint
  }
)

(define-map farmer-collateral
  { farmer: principal }
  { amount: uint }
)

(define-map farmer-loan-history
  { farmer: principal }
  {
    total-loans: uint,
    total-repaid: uint,
    active-loans: uint,
    total-borrowed: uint,
    total-repaid-amount: uint
  }
)

(define-map bank-admins
  { admin: principal }
  { active: bool }
)

;; Private Functions
(define-private (calculate-repayment-amount (principal-amount uint) (interest-rate uint))
  (let
    (
      (interest (/ (* principal-amount interest-rate) u100))
    )
    (+ principal-amount interest)
  )
)

(define-private (is-loan-defaulted (loan-id uint))
  (match (map-get? loans { loan-id: loan-id })
    loan-data
      (and
        (is-eq (get status loan-data) status-active)
        (> stacks-block-height (+ (get repayment-due-block loan-data) (var-get harvest-grace-period)))
      )
    false
  )
)

(define-private (update-farmer-history (farmer principal) (loan-amount uint) (is-new-loan bool))
  (let
    (
      (current-history (default-to
        { total-loans: u0, total-repaid: u0, active-loans: u0, total-borrowed: u0, total-repaid-amount: u0 }
        (map-get? farmer-loan-history { farmer: farmer })
      ))
    )
    (if is-new-loan
      (map-set farmer-loan-history
        { farmer: farmer }
        {
          total-loans: (+ (get total-loans current-history) u1),
          total-repaid: (get total-repaid current-history),
          active-loans: (+ (get active-loans current-history) u1),
          total-borrowed: (+ (get total-borrowed current-history) loan-amount),
          total-repaid-amount: (get total-repaid-amount current-history)
        }
      )
      (map-set farmer-loan-history
        { farmer: farmer }
        {
          total-loans: (get total-loans current-history),
          total-repaid: (+ (get total-repaid current-history) u1),
          active-loans: (- (get active-loans current-history) u1),
          total-borrowed: (get total-borrowed current-history),
          total-repaid-amount: (+ (get total-repaid-amount current-history) loan-amount)
        }
      )
    )
    true
  )
)

;; Read-only Functions
(define-read-only (get-bank-treasury)
  (ok (var-get bank-treasury))
)

(define-read-only (get-loan-details (loan-id uint))
  (ok (map-get? loans { loan-id: loan-id }))
)

(define-read-only (get-farmer-collateral (farmer principal))
  (ok (default-to { amount: u0 } (map-get? farmer-collateral { farmer: farmer })))
)

(define-read-only (get-farmer-history (farmer principal))
  (ok (default-to
    { total-loans: u0, total-repaid: u0, active-loans: u0, total-borrowed: u0, total-repaid-amount: u0 }
    (map-get? farmer-loan-history { farmer: farmer })
  ))
)

(define-read-only (get-total-loans-issued)
  (ok (var-get total-loans-issued))
)

(define-read-only (get-total-loans-repaid)
  (ok (var-get total-loans-repaid))
)

(define-read-only (get-total-loans-defaulted)
  (ok (var-get total-loans-defaulted))
)

(define-read-only (get-loan-counter)
  (ok (var-get loan-counter))
)

(define-read-only (get-min-collateral-ratio)
  (ok (var-get min-collateral-ratio))
)

(define-read-only (get-base-interest-rate)
  (ok (var-get base-interest-rate))
)

(define-read-only (get-max-loan-amount)
  (ok (var-get max-loan-amount))
)

(define-read-only (get-min-loan-amount)
  (ok (var-get min-loan-amount))
)

(define-read-only (calculate-required-collateral (loan-amount uint))
  (ok (/ (* loan-amount (var-get min-collateral-ratio)) u100))
)

(define-read-only (calculate-total-repayment (loan-amount uint))
  (ok (calculate-repayment-amount loan-amount (var-get base-interest-rate)))
)

(define-read-only (is-admin (address principal))
  (ok (default-to false (get active (map-get? bank-admins { admin: address }))))
)

(define-read-only (check-loan-status (loan-id uint))
  (match (map-get? loans { loan-id: loan-id })
    loan-data
      (if (is-loan-defaulted loan-id)
        (ok { status: "defaulted", loan: loan-data })
        (ok { status: "active", loan: loan-data })
      )
    err-not-found
  )
)

;; Public Functions - Farmer Operations
(define-public (deposit-collateral (amount uint))
  (let
    (
      (current-collateral (default-to { amount: u0 } (map-get? farmer-collateral { farmer: tx-sender })))
    )
    (asserts! (> amount u0) err-invalid-amount)
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (map-set farmer-collateral
      { farmer: tx-sender }
      { amount: (+ (get amount current-collateral) amount) }
    )
    (ok true)
  )
)

(define-public (request-seed-loan (amount uint) (harvest-cycle-blocks uint))
  (let
    (
      (required-collateral (/ (* amount (var-get min-collateral-ratio)) u100))
      (farmer-collateral-data (default-to { amount: u0 } (map-get? farmer-collateral { farmer: tx-sender })))
      (new-loan-id (+ (var-get loan-counter) u1))
      (repayment-due (+ stacks-block-height harvest-cycle-blocks))
    )
    (asserts! (>= amount (var-get min-loan-amount)) err-invalid-amount)
    (asserts! (<= amount (var-get max-loan-amount)) err-invalid-amount)
    (asserts! (> harvest-cycle-blocks u0) err-invalid-params)
    (asserts! (>= (get amount farmer-collateral-data) required-collateral) err-insufficient-collateral)
    (asserts! (>= (var-get bank-treasury) amount) err-insufficient-funds)
    
    ;; Create loan record
    (map-set loans
      { loan-id: new-loan-id }
      {
        borrower: tx-sender,
        amount: amount,
        collateral: required-collateral,
        interest-rate: (var-get base-interest-rate),
        harvest-cycle-blocks: harvest-cycle-blocks,
        repayment-due-block: repayment-due,
        amount-repaid: u0,
        status: status-active,
        created-at-block: stacks-block-height
      }
    )
    
    ;; Update collateral (lock it for this loan)
    (map-set farmer-collateral
      { farmer: tx-sender }
      { amount: (- (get amount farmer-collateral-data) required-collateral) }
    )
    
    ;; Transfer loan amount to farmer
    (try! (as-contract (stx-transfer? amount tx-sender (unwrap-panic (some tx-sender)))))
    
    ;; Update bank treasury and counters
    (var-set bank-treasury (- (var-get bank-treasury) amount))
    (var-set loan-counter new-loan-id)
    (var-set total-loans-issued (+ (var-get total-loans-issued) u1))
    
    ;; Update farmer history
    (update-farmer-history tx-sender amount true)
    
    (ok new-loan-id)
  )
)

(define-public (repay-loan (loan-id uint) (amount uint))
  (let
    (
      (loan-data (unwrap! (map-get? loans { loan-id: loan-id }) err-not-found))
      (total-due (calculate-repayment-amount (get amount loan-data) (get interest-rate loan-data)))
      (remaining-due (- total-due (get amount-repaid loan-data)))
    )
    (asserts! (is-eq (get borrower loan-data) tx-sender) err-unauthorized)
    (asserts! (is-eq (get status loan-data) status-active) err-loan-not-active)
    (asserts! (not (is-loan-defaulted loan-id)) err-loan-defaulted)
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (<= amount remaining-due) err-invalid-amount)
    
    ;; Transfer repayment to contract
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    (let
      (
        (new-amount-repaid (+ (get amount-repaid loan-data) amount))
        (is-fully-repaid (>= new-amount-repaid total-due))
      )
      ;; Update loan record
      (map-set loans
        { loan-id: loan-id }
        (merge loan-data {
          amount-repaid: new-amount-repaid,
          status: (if is-fully-repaid status-repaid (get status loan-data))
        })
      )
      
      ;; Update bank treasury
      (var-set bank-treasury (+ (var-get bank-treasury) amount))
      
      ;; If fully repaid, release collateral and update stats
      (if is-fully-repaid
        (begin
          (let
            (
              (farmer-collateral-data (default-to { amount: u0 } (map-get? farmer-collateral { farmer: tx-sender })))
            )
            (map-set farmer-collateral
              { farmer: tx-sender }
              { amount: (+ (get amount farmer-collateral-data) (get collateral loan-data)) }
            )
          )
          (var-set total-loans-repaid (+ (var-get total-loans-repaid) u1))
          (update-farmer-history tx-sender (get amount loan-data) false)
          (ok { fully-repaid: true, loan-id: loan-id })
        )
        (ok { fully-repaid: false, loan-id: loan-id })
      )
    )
  )
)

(define-public (withdraw-collateral (amount uint))
  (let
    (
      (farmer-collateral-data (unwrap! (map-get? farmer-collateral { farmer: tx-sender }) err-no-collateral))
    )
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (>= (get amount farmer-collateral-data) amount) err-insufficient-collateral)
    
    ;; Update collateral balance
    (map-set farmer-collateral
      { farmer: tx-sender }
      { amount: (- (get amount farmer-collateral-data) amount) }
    )
    
    ;; Transfer collateral back to farmer
    (try! (as-contract (stx-transfer? amount tx-sender (unwrap-panic (some tx-sender)))))
    
    (ok true)
  )
)

;; Public Functions - Admin Operations
(define-public (fund-bank (amount uint))
  (begin
    (asserts! (> amount u0) err-invalid-amount)
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (var-set bank-treasury (+ (var-get bank-treasury) amount))
    (ok true)
  )
)

(define-public (withdraw-from-bank (amount uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (>= (var-get bank-treasury) amount) err-insufficient-funds)
    (var-set bank-treasury (- (var-get bank-treasury) amount))
    (try! (as-contract (stx-transfer? amount tx-sender contract-owner)))
    (ok true)
  )
)

(define-public (set-min-collateral-ratio (new-ratio uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (>= new-ratio u100) err-invalid-params)
    (var-set min-collateral-ratio new-ratio)
    (ok true)
  )
)

(define-public (set-base-interest-rate (new-rate uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-rate u100) err-invalid-params)
    (var-set base-interest-rate new-rate)
    (ok true)
  )
)

(define-public (set-max-loan-amount (new-max uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-max u0) err-invalid-params)
    (var-set max-loan-amount new-max)
    (ok true)
  )
)

(define-public (set-min-loan-amount (new-min uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-min u0) err-invalid-params)
    (var-set min-loan-amount new-min)
    (ok true)
  )
)

(define-public (set-harvest-grace-period (new-period uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-period u0) err-invalid-params)
    (var-set harvest-grace-period new-period)
    (ok true)
  )
)

(define-public (add-admin (admin principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set bank-admins { admin: admin } { active: true })
    (ok true)
  )
)

(define-public (remove-admin (admin principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set bank-admins { admin: admin } { active: false })
    (ok true)
  )
)

(define-public (liquidate-defaulted-loan (loan-id uint))
  (let
    (
      (loan-data (unwrap! (map-get? loans { loan-id: loan-id }) err-not-found))
    )
    (asserts! (is-loan-defaulted loan-id) err-repayment-not-due)
    (asserts! (is-eq (get status loan-data) status-active) err-loan-not-active)
    
    ;; Mark loan as defaulted
    (map-set loans
      { loan-id: loan-id }
      (merge loan-data { status: status-defaulted })
    )
    
    ;; Transfer collateral to bank treasury
    (var-set bank-treasury (+ (var-get bank-treasury) (get collateral loan-data)))
    (var-set total-loans-defaulted (+ (var-get total-loans-defaulted) u1))
    
    ;; Update farmer history
    (let
      (
        (current-history (default-to
          { total-loans: u0, total-repaid: u0, active-loans: u0, total-borrowed: u0, total-repaid-amount: u0 }
          (map-get? farmer-loan-history { farmer: (get borrower loan-data) })
        ))
      )
      (map-set farmer-loan-history
        { farmer: (get borrower loan-data) }
        (merge current-history { active-loans: (- (get active-loans current-history) u1) })
      )
    )
    
    (ok true)
  )
)

;; title: farmers-seed-bank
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

