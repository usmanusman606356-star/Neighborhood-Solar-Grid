;; title: energy-sharing
;; version: 1.0.0
;; summary: Distribute excess solar energy within the community grid efficiently
;; description: This contract manages the distribution of excess solar energy among community members,
;;              implementing fair allocation algorithms and tracking energy credits and consumption.

;; Error constants
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_NOT_FOUND (err u201))
(define-constant ERR_INSUFFICIENT_ENERGY (err u202))
(define-constant ERR_INVALID_INPUT (err u203))
(define-constant ERR_ALREADY_CLAIMED (err u204))
(define-constant ERR_DISTRIBUTION_LOCKED (err u205))

;; Distribution priority constants
(define-constant PRIORITY_HIGH u1)
(define-constant PRIORITY_MEDIUM u2)
(define-constant PRIORITY_LOW u3)

;; Distribution status constants
(define-constant DIST_PENDING "PENDING")
(define-constant DIST_ACTIVE "ACTIVE")
(define-constant DIST_COMPLETED "COMPLETED")
(define-constant DIST_CANCELLED "CANCELLED")

;; Contract owner (community administrator)
(define-constant CONTRACT_OWNER tx-sender)

;; Maximum energy allocation per household (kWh)
(define-constant MAX_DAILY_ALLOCATION u100)

;; Energy credit conversion rate (credits per kWh)
(define-constant CREDITS_PER_KWH u10)

;; Data structures

;; Community members energy profile
(define-map community-members
  principal
  {
    priority-level: uint,
    daily-consumption-kwh: uint,
    energy-credits: uint,
    total-received: uint,
    total-contributed: uint,
    member-since: uint,
    active: bool
  }
)

;; Daily energy pool for distribution
(define-map energy-pools
  { date: uint }
  {
    total-available: uint,
    total-distributed: uint,
    total-claimed: uint,
    contributors: (list 20 principal),
    distribution-status: (string-ascii 20)
  }
)

;; Energy allocation records
(define-map energy-allocations
  { member: principal, date: uint }
  {
    allocated-kwh: uint,
    claimed-kwh: uint,
    allocation-time: uint,
    priority-used: uint,
    credits-earned: uint
  }
)

;; Real-time energy contributions
(define-map energy-contributions
  { contributor: principal, date: uint }
  {
    contributed-kwh: uint,
    excess-available: uint,
    timestamp: uint,
    rate-per-kwh: uint
  }
)

;; Energy sharing requests
(define-map sharing-requests
  { requester: principal, request-id: (string-ascii 64) }
  {
    requested-kwh: uint,
    max-rate: uint,
    urgency: uint,
    timestamp: uint,
    fulfilled: bool
  }
)

;; Global energy sharing statistics
(define-data-var total-energy-shared uint u0)
(define-data-var total-community-members uint u0)
(define-data-var current-pool-energy uint u0)
(define-data-var distribution-round uint u0)

;; Community membership management

;; Register as community member
(define-public (register-member 
    (daily-consumption-kwh uint)
    (priority-level uint)
  )
  (let ((member tx-sender))
    (asserts! (is-none (map-get? community-members member)) ERR_ALREADY_CLAIMED)
    (asserts! (<= daily-consumption-kwh MAX_DAILY_ALLOCATION) ERR_INVALID_INPUT)
    (asserts! (and (>= priority-level PRIORITY_HIGH) (<= priority-level PRIORITY_LOW)) ERR_INVALID_INPUT)
    
    (map-set community-members
      member
      {
        priority-level: priority-level,
        daily-consumption-kwh: daily-consumption-kwh,
        energy-credits: u0,
        total-received: u0,
        total-contributed: u0,
        member-since: stacks-block-height,
        active: true
      }
    )
    
    (var-set total-community-members (+ (var-get total-community-members) u1))
    (ok "Successfully registered as community member")
  )
)

;; Update member consumption profile
(define-public (update-consumption-profile (new-daily-consumption uint))
  (let (
    (member tx-sender)
    (member-data (unwrap! (map-get? community-members member) ERR_NOT_FOUND))
  )
    (asserts! (get active member-data) ERR_UNAUTHORIZED)
    (asserts! (<= new-daily-consumption MAX_DAILY_ALLOCATION) ERR_INVALID_INPUT)
    
    (map-set community-members
      member
      (merge member-data { daily-consumption-kwh: new-daily-consumption })
    )
    
    (ok "Consumption profile updated")
  )
)

;; Energy contribution and distribution

;; Contribute excess energy to community pool
(define-public (contribute-energy
    (date uint)
    (excess-kwh uint)
    (rate-per-kwh uint)
  )
  (let (
    (contributor tx-sender)
    (member-data (unwrap! (map-get? community-members contributor) ERR_NOT_FOUND))
    (current-pool (default-to 
      { total-available: u0, total-distributed: u0, total-claimed: u0, 
        contributors: (list), distribution-status: DIST_PENDING }
      (map-get? energy-pools { date: date })
    ))
  )
    (asserts! (get active member-data) ERR_UNAUTHORIZED)
    (asserts! (> excess-kwh u0) ERR_INVALID_INPUT)
    (asserts! (> rate-per-kwh u0) ERR_INVALID_INPUT)
    
    ;; Record energy contribution
    (map-set energy-contributions
      { contributor: contributor, date: date }
      {
        contributed-kwh: excess-kwh,
        excess-available: excess-kwh,
        timestamp: stacks-block-height,
        rate-per-kwh: rate-per-kwh
      }
    )
    
    ;; Update energy pool
    (map-set energy-pools
      { date: date }
      {
        total-available: (+ (get total-available current-pool) excess-kwh),
        total-distributed: (get total-distributed current-pool),
        total-claimed: (get total-claimed current-pool),
        contributors: (unwrap! (as-max-len? 
          (append (get contributors current-pool) contributor) u20) ERR_INVALID_INPUT),
        distribution-status: DIST_ACTIVE
      }
    )
    
    ;; Update member contribution statistics
    (map-set community-members
      contributor
      (merge member-data {
        total-contributed: (+ (get total-contributed member-data) excess-kwh),
        energy-credits: (+ (get energy-credits member-data) (* excess-kwh CREDITS_PER_KWH))
      })
    )
    
    ;; Update global statistics
    (var-set current-pool-energy (+ (var-get current-pool-energy) excess-kwh))
    
    (ok "Energy contributed to community pool")
  )
)

;; Request energy from community pool
(define-public (request-energy
    (request-id (string-ascii 64))
    (requested-kwh uint)
    (max-rate uint)
    (urgency uint)
  )
  (let (
    (requester tx-sender)
    (member-data (unwrap! (map-get? community-members requester) ERR_NOT_FOUND))
  )
    (asserts! (get active member-data) ERR_UNAUTHORIZED)
    (asserts! (> requested-kwh u0) ERR_INVALID_INPUT)
    (asserts! (<= requested-kwh MAX_DAILY_ALLOCATION) ERR_INVALID_INPUT)
    (asserts! (and (>= urgency PRIORITY_HIGH) (<= urgency PRIORITY_LOW)) ERR_INVALID_INPUT)
    (asserts! (is-none (map-get? sharing-requests { requester: requester, request-id: request-id })) ERR_ALREADY_CLAIMED)
    
    (map-set sharing-requests
      { requester: requester, request-id: request-id }
      {
        requested-kwh: requested-kwh,
        max-rate: max-rate,
        urgency: urgency,
        timestamp: stacks-block-height,
        fulfilled: false
      }
    )
    
    (ok "Energy request submitted")
  )
)

;; Distribute energy based on priority and availability
(define-public (distribute-energy
    (date uint)
    (member principal)
    (allocation-kwh uint)
  )
  (let (
    (member-data (unwrap! (map-get? community-members member) ERR_NOT_FOUND))
    (pool-data (unwrap! (map-get? energy-pools { date: date }) ERR_NOT_FOUND))
    (existing-allocation (map-get? energy-allocations { member: member, date: date }))
  )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get distribution-status pool-data) DIST_ACTIVE) ERR_DISTRIBUTION_LOCKED)
    (asserts! (get active member-data) ERR_UNAUTHORIZED)
    (asserts! (> allocation-kwh u0) ERR_INVALID_INPUT)
    (asserts! (<= allocation-kwh (- (get total-available pool-data) (get total-distributed pool-data))) ERR_INSUFFICIENT_ENERGY)
    (asserts! (is-none existing-allocation) ERR_ALREADY_CLAIMED)
    
    ;; Calculate credits earned
    (let ((credits-earned (* allocation-kwh CREDITS_PER_KWH)))
      ;; Record allocation
      (map-set energy-allocations
        { member: member, date: date }
        {
          allocated-kwh: allocation-kwh,
          claimed-kwh: u0,
          allocation-time: stacks-block-height,
          priority-used: (get priority-level member-data),
          credits-earned: credits-earned
        }
      )
      
      ;; Update pool distribution
      (map-set energy-pools
        { date: date }
        (merge pool-data {
          total-distributed: (+ (get total-distributed pool-data) allocation-kwh)
        })
      )
      
      ;; Update member statistics
      (map-set community-members
        member
        (merge member-data {
          total-received: (+ (get total-received member-data) allocation-kwh),
          energy-credits: (+ (get energy-credits member-data) credits-earned)
        })
      )
      
      (ok "Energy allocated successfully")
    )
  )
)

;; Claim allocated energy
(define-public (claim-energy (date uint) (claim-kwh uint))
  (let (
    (member tx-sender)
    (allocation (unwrap! (map-get? energy-allocations { member: member, date: date }) ERR_NOT_FOUND))
    (available-to-claim (- (get allocated-kwh allocation) (get claimed-kwh allocation)))
  )
    (asserts! (> claim-kwh u0) ERR_INVALID_INPUT)
    (asserts! (<= claim-kwh available-to-claim) ERR_INSUFFICIENT_ENERGY)
    
    ;; Update allocation claim
    (map-set energy-allocations
      { member: member, date: date }
      (merge allocation {
        claimed-kwh: (+ (get claimed-kwh allocation) claim-kwh)
      })
    )
    
    ;; Update pool claimed amount
    (map-set energy-pools
      { date: date }
      (merge (unwrap! (map-get? energy-pools { date: date }) ERR_NOT_FOUND) {
        total-claimed: (+ (get total-claimed 
          (unwrap! (map-get? energy-pools { date: date }) ERR_NOT_FOUND)) claim-kwh)
      })
    )
    
    ;; Update global statistics
    (var-set total-energy-shared (+ (var-get total-energy-shared) claim-kwh))
    
    (ok "Energy claimed successfully")
  )
)

;; Private helper functions

;; Calculate energy distribution priority score
(define-private (calculate-priority-score 
    (member-priority uint)
    (consumption uint)
    (credits uint)
  )
  (let (
    (priority-weight (if (is-eq member-priority PRIORITY_HIGH) u100
                        (if (is-eq member-priority PRIORITY_MEDIUM) u75 u50)))
    (consumption-weight (/ consumption u10))
    (credit-weight (/ credits u100))
  )
    (+ priority-weight consumption-weight credit-weight)
  )
)

;; Read-only functions

;; Get member profile
(define-read-only (get-member-profile (member principal))
  (map-get? community-members member)
)

;; Get energy pool status
(define-read-only (get-energy-pool (date uint))
  (map-get? energy-pools { date: date })
)

;; Get member allocation for specific date
(define-read-only (get-member-allocation (member principal) (date uint))
  (map-get? energy-allocations { member: member, date: date })
)

;; Get energy contribution details
(define-read-only (get-contribution (contributor principal) (date uint))
  (map-get? energy-contributions { contributor: contributor, date: date })
)

;; Get sharing request details
(define-read-only (get-sharing-request (requester principal) (request-id (string-ascii 64)))
  (map-get? sharing-requests { requester: requester, request-id: request-id })
)

;; Check available energy for claiming
(define-read-only (get-available-energy (member principal) (date uint))
  (match (get-member-allocation member date)
    some-allocation 
    (some (- (get allocated-kwh some-allocation) (get claimed-kwh some-allocation)))
    none
  )
)

;; Get community energy statistics
(define-read-only (get-energy-stats)
  {
    total-energy-shared: (var-get total-energy-shared),
    total-community-members: (var-get total-community-members),
    current-pool-energy: (var-get current-pool-energy),
    distribution-round: (var-get distribution-round)
  }
)

;; Calculate member sharing efficiency
(define-read-only (get-sharing-efficiency (member principal))
  (match (get-member-profile member)
    some-member 
    (let (
      (contributed (get total-contributed some-member))
      (received (get total-received some-member))
      (efficiency (if (> received u0)
                     (/ (* contributed u100) received)
                     u0))
    )
      (some efficiency)
    )
    none
  )
)

;; Check if member is eligible for priority allocation
(define-read-only (is-eligible-for-priority (member principal))
  (match (get-member-profile member)
    some-member 
    (and (get active some-member)
         (is-eq (get priority-level some-member) PRIORITY_HIGH)
         (> (get energy-credits some-member) u50))
    false
  )
)
