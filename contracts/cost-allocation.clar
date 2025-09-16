;; title: cost-allocation
;; version: 1.0.0
;; summary: Split installation and maintenance costs fairly across community participants
;; description: This contract manages the fair distribution of solar installation and maintenance costs,
;;              processing automated payments and managing reserve funds for shared infrastructure.

;; Error constants
(define-constant ERR_UNAUTHORIZED (err u300))
(define-constant ERR_NOT_FOUND (err u301))
(define-constant ERR_INSUFFICIENT_FUNDS (err u302))
(define-constant ERR_INVALID_INPUT (err u303))
(define-constant ERR_ALREADY_PAID (err u304))
(define-constant ERR_PAYMENT_EXPIRED (err u305))
(define-constant ERR_PROJECT_COMPLETED (err u306))

;; Cost allocation types
(define-constant COST_INSTALLATION "INSTALLATION")
(define-constant COST_MAINTENANCE "MAINTENANCE")
(define-constant COST_UPGRADE "UPGRADE")
(define-constant COST_INSURANCE "INSURANCE")
(define-constant COST_ADMINISTRATION "ADMINISTRATION")

;; Payment status constants
(define-constant STATUS_PENDING "PENDING")
(define-constant STATUS_PAID "PAID")
(define-constant STATUS_OVERDUE "OVERDUE")
(define-constant STATUS_CANCELLED "CANCELLED")

;; Allocation method constants
(define-constant METHOD_EQUAL_SHARE "EQUAL_SHARE")
(define-constant METHOD_CAPACITY_BASED "CAPACITY_BASED")
(define-constant METHOD_USAGE_BASED "USAGE_BASED")
(define-constant METHOD_HYBRID "HYBRID")

;; Contract owner (community administrator)
(define-constant CONTRACT_OWNER tx-sender)

;; Payment deadline (blocks)
(define-constant PAYMENT_DEADLINE_BLOCKS u4320) ;; ~30 days

;; Late payment penalty rate (percentage)
(define-constant LATE_PAYMENT_PENALTY u5) ;; 5%

;; Reserve fund minimum percentage
(define-constant RESERVE_FUND_MINIMUM u20) ;; 20%

;; Data structures

;; Community cost projects
(define-map cost-projects
  { project-id: (string-ascii 64) }
  {
    project-name: (string-utf8 200),
    total-cost: uint,
    cost-type: (string-ascii 20),
    allocation-method: (string-ascii 20),
    participants: (list 50 principal),
    created-date: uint,
    deadline: uint,
    completed: bool,
    total-collected: uint
  }
)

;; Individual cost allocations
(define-map cost-allocations
  { project-id: (string-ascii 64), participant: principal }
  {
    allocated-amount: uint,
    paid-amount: uint,
    payment-status: (string-ascii 20),
    allocation-percentage: uint,
    due-date: uint,
    penalty-amount: uint
  }
)

;; Payment history
(define-map payment-history
  { participant: principal, payment-id: (string-ascii 64) }
  {
    project-id: (string-ascii 64),
    amount: uint,
    payment-date: uint,
    payment-method: (string-ascii 20),
    late-penalty: uint
  }
)

;; Community financial pool
(define-map community-funds
  { fund-type: (string-ascii 20) }
  {
    total-balance: uint,
    allocated-amount: uint,
    available-balance: uint,
    last-updated: uint
  }
)

;; Participant financial profiles
(define-map participant-finances
  principal
  {
    total-contributed: uint,
    total-outstanding: uint,
    payment-history-count: uint,
    credit-score: uint,
    late-payments: uint,
    member-since: uint
  }
)

;; Global cost tracking
(define-data-var total-community-investments uint u0)
(define-data-var total-participants uint u0)
(define-data-var reserve-fund-balance uint u0)
(define-data-var project-counter uint u0)

;; Cost project management

;; Create a new cost allocation project
(define-public (create-cost-project
    (project-id (string-ascii 64))
    (project-name (string-utf8 200))
    (total-cost uint)
    (cost-type (string-ascii 20))
    (allocation-method (string-ascii 20))
    (participants (list 50 principal))
    (deadline-blocks uint)
  )
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (is-none (map-get? cost-projects { project-id: project-id })) ERR_ALREADY_PAID)
    (asserts! (> (len project-id) u0) ERR_INVALID_INPUT)
    (asserts! (> total-cost u0) ERR_INVALID_INPUT)
    (asserts! (> (len participants) u0) ERR_INVALID_INPUT)
    (asserts! (or (is-eq cost-type COST_INSTALLATION)
                  (or (is-eq cost-type COST_MAINTENANCE)
                      (or (is-eq cost-type COST_UPGRADE)
                          (or (is-eq cost-type COST_INSURANCE)
                              (is-eq cost-type COST_ADMINISTRATION))))) ERR_INVALID_INPUT)
    
    ;; Create the project
    (map-set cost-projects
      { project-id: project-id }
      {
        project-name: project-name,
        total-cost: total-cost,
        cost-type: cost-type,
        allocation-method: allocation-method,
        participants: participants,
        created-date: stacks-block-height,
        deadline: (+ stacks-block-height deadline-blocks),
        completed: false,
        total-collected: u0
      }
    )
    
    ;; Initialize allocations for participants
    (unwrap! (allocate-costs-to-participants project-id participants total-cost allocation-method) ERR_INVALID_INPUT)
    
    ;; Update global statistics
    (var-set project-counter (+ (var-get project-counter) u1))
    
    (ok "Cost allocation project created successfully")
  )
)

;; Allocate costs to participants based on method
(define-private (allocate-costs-to-participants
    (project-id (string-ascii 64))
    (participants (list 50 principal))
    (total-cost uint)
    (method (string-ascii 20))
  )
  (let (
    (participant-count (len participants))
    (equal-share (/ total-cost participant-count))
  )
    ;; For simplicity, implementing equal share allocation
    ;; In a real implementation, this would include capacity-based and usage-based calculations
    (begin
      (fold allocate-single-participant
            participants
            { project-id: project-id, amount: equal-share, method: method })
      (ok true)
    )
  )
)

;; Allocate cost to a single participant
(define-private (allocate-single-participant
    (participant principal)
    (context { project-id: (string-ascii 64), amount: uint, method: (string-ascii 20) })
  )
  (let (
    (project-id (get project-id context))
    (allocated-amount (get amount context))
    (due-date (+ stacks-block-height PAYMENT_DEADLINE_BLOCKS))
    (allocation-percentage (/ (* allocated-amount u100) 
                             (get total-cost (unwrap-panic (map-get? cost-projects { project-id: project-id })))))
  )
    (map-set cost-allocations
      { project-id: project-id, participant: participant }
      {
        allocated-amount: allocated-amount,
        paid-amount: u0,
        payment-status: STATUS_PENDING,
        allocation-percentage: allocation-percentage,
        due-date: due-date,
        penalty-amount: u0
      }
    )
    
    ;; Initialize participant financial profile if not exists
    (if (is-none (map-get? participant-finances participant))
        (map-set participant-finances
          participant
          {
            total-contributed: u0,
            total-outstanding: allocated-amount,
            payment-history-count: u0,
            credit-score: u100,
            late-payments: u0,
            member-since: stacks-block-height
          }
        )
        (map-set participant-finances
          participant
          (merge (unwrap-panic (map-get? participant-finances participant))
                 { total-outstanding: (+ (get total-outstanding 
                   (unwrap-panic (map-get? participant-finances participant))) allocated-amount) })
        )
    )
    
    context
  )
)

;; Process payment from participant
(define-public (make-payment
    (project-id (string-ascii 64))
    (payment-id (string-ascii 64))
    (amount uint)
  )
  (let (
    (participant tx-sender)
    (allocation (unwrap! (map-get? cost-allocations { project-id: project-id, participant: participant }) ERR_NOT_FOUND))
    (project (unwrap! (map-get? cost-projects { project-id: project-id }) ERR_NOT_FOUND))
    (participant-profile (unwrap! (map-get? participant-finances participant) ERR_NOT_FOUND))
    (remaining-balance (- (get allocated-amount allocation) (get paid-amount allocation)))
    (is-late (> stacks-block-height (get due-date allocation)))
    (penalty-amount (if is-late 
                       (/ (* remaining-balance LATE_PAYMENT_PENALTY) u100) 
                       u0))
    (total-payment-required (+ remaining-balance penalty-amount))
  )
    (asserts! (not (get completed project)) ERR_PROJECT_COMPLETED)
    (asserts! (> amount u0) ERR_INVALID_INPUT)
    (asserts! (<= amount total-payment-required) ERR_INVALID_INPUT)
    (asserts! (is-eq (get payment-status allocation) STATUS_PENDING) ERR_ALREADY_PAID)
    
    ;; Update allocation payment status
    (let (
      (new-paid-amount (+ (get paid-amount allocation) amount))
      (is-fully-paid (>= new-paid-amount (get allocated-amount allocation)))
    )
      (map-set cost-allocations
        { project-id: project-id, participant: participant }
        (merge allocation {
          paid-amount: new-paid-amount,
          payment-status: (if is-fully-paid STATUS_PAID STATUS_PENDING),
          penalty-amount: (+ (get penalty-amount allocation) penalty-amount)
        })
      )
      
      ;; Record payment history
      (map-set payment-history
        { participant: participant, payment-id: payment-id }
        {
          project-id: project-id,
          amount: amount,
          payment-date: stacks-block-height,
          payment-method: "CRYPTO",
          late-penalty: penalty-amount
        }
      )
      
      ;; Update project total collected
      (map-set cost-projects
        { project-id: project-id }
        (merge project {
          total-collected: (+ (get total-collected project) amount)
        })
      )
      
      ;; Update participant financial profile
      (map-set participant-finances
        participant
        (merge participant-profile {
          total-contributed: (+ (get total-contributed participant-profile) amount),
          total-outstanding: (- (get total-outstanding participant-profile) (- amount penalty-amount)),
          payment-history-count: (+ (get payment-history-count participant-profile) u1),
          late-payments: (if is-late 
                            (+ (get late-payments participant-profile) u1)
                            (get late-payments participant-profile)),
          credit-score: (calculate-credit-score participant-profile is-late amount)
        })
      )
      
      ;; Update global investment tracking
      (var-set total-community-investments (+ (var-get total-community-investments) amount))
      
      ;; Allocate to reserve fund
      (let ((reserve-amount (/ (* amount RESERVE_FUND_MINIMUM) u100)))
        (var-set reserve-fund-balance (+ (var-get reserve-fund-balance) reserve-amount))
      )
      
      (ok "Payment processed successfully")
    )
  )
)

;; Calculate credit score based on payment history
(define-private (calculate-credit-score
    (profile { total-contributed: uint, total-outstanding: uint, payment-history-count: uint, 
               credit-score: uint, late-payments: uint, member-since: uint })
    (is-late bool)
    (payment-amount uint)
  )
  (let (
    (base-score (get credit-score profile))
    (late-penalty (if is-late u10 u0))
    (payment-boost (/ payment-amount u1000)) ;; Small boost for larger payments
    (consistency-bonus (if (> (get payment-history-count profile) u5) u5 u0))
    (new-score (+ (- base-score late-penalty) payment-boost consistency-bonus))
  )
    (if (> new-score u100) u100 new-score)
  )
)

;; Distribute funds from reserve for maintenance
(define-public (distribute-reserve-funds
    (recipient principal)
    (amount uint)
    (purpose (string-ascii 50))
  )
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (<= amount (var-get reserve-fund-balance)) ERR_INSUFFICIENT_FUNDS)
    (asserts! (> amount u0) ERR_INVALID_INPUT)
    
    (var-set reserve-fund-balance (- (var-get reserve-fund-balance) amount))
    
    ;; In a real implementation, this would transfer STX to the recipient
    ;; For now, we just track the distribution
    
    (ok "Reserve funds distributed successfully")
  )
)

;; Read-only functions

;; Get project details
(define-read-only (get-project (project-id (string-ascii 64)))
  (map-get? cost-projects { project-id: project-id })
)

;; Get participant allocation
(define-read-only (get-allocation (project-id (string-ascii 64)) (participant principal))
  (map-get? cost-allocations { project-id: project-id, participant: participant })
)

;; Get payment history
(define-read-only (get-payment-history (participant principal) (payment-id (string-ascii 64)))
  (map-get? payment-history { participant: participant, payment-id: payment-id })
)

;; Get participant financial profile
(define-read-only (get-participant-finances (participant principal))
  (map-get? participant-finances participant)
)

;; Get community fund status
(define-read-only (get-community-fund (fund-type (string-ascii 20)))
  (map-get? community-funds { fund-type: fund-type })
)

;; Calculate outstanding balance for participant
(define-read-only (get-outstanding-balance (project-id (string-ascii 64)) (participant principal))
  (match (get-allocation project-id participant)
    some-allocation 
    (let (
      (allocated (get allocated-amount some-allocation))
      (paid (get paid-amount some-allocation))
      (penalty (get penalty-amount some-allocation))
    )
      (some (+ (- allocated paid) penalty))
    )
    none
  )
)

;; Check if project is fully funded
(define-read-only (is-project-fully-funded (project-id (string-ascii 64)))
  (match (get-project project-id)
    some-project 
    (>= (get total-collected some-project) (get total-cost some-project))
    false
  )
)

;; Get project funding progress
(define-read-only (get-funding-progress (project-id (string-ascii 64)))
  (match (get-project project-id)
    some-project 
    (let (
      (collected (get total-collected some-project))
      (total (get total-cost some-project))
      (percentage (if (> total u0) (/ (* collected u100) total) u0))
    )
      (some { collected: collected, total: total, percentage: percentage })
    )
    none
  )
)

;; Get community investment statistics
(define-read-only (get-investment-stats)
  {
    total-community-investments: (var-get total-community-investments),
    total-participants: (var-get total-participants),
    reserve-fund-balance: (var-get reserve-fund-balance),
    total-projects: (var-get project-counter)
  }
)

;; Calculate participant's credit rating
(define-read-only (get-credit-rating (participant principal))
  (match (get-participant-finances participant)
    some-profile 
    (let (
      (score (get credit-score some-profile))
      (rating (if (>= score u90) "EXCELLENT"
                  (if (>= score u75) "GOOD"
                      (if (>= score u60) "FAIR" "POOR"))))
    )
      (some { score: score, rating: rating })
    )
    none
  )
)
