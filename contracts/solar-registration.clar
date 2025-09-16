;; title: solar-registration
;; version: 1.0.0
;; summary: Register solar installations and manage production capacity within the community grid
;; description: This contract handles the registration, verification, and management of solar installations
;;              within the neighborhood solar grid, tracking capacity, production, and performance metrics.

;; Error constants
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_NOT_FOUND (err u101))
(define-constant ERR_ALREADY_EXISTS (err u102))
(define-constant ERR_INVALID_INPUT (err u103))
(define-constant ERR_INSTALLATION_OFFLINE (err u104))
(define-constant ERR_INSUFFICIENT_CAPACITY (err u105))

;; Installation status constants
(define-constant STATUS_PENDING "PENDING")
(define-constant STATUS_ACTIVE "ACTIVE")
(define-constant STATUS_MAINTENANCE "MAINTENANCE")
(define-constant STATUS_OFFLINE "OFFLINE")
(define-constant STATUS_DECOMMISSIONED "DECOMMISSIONED")

;; Installation type constants
(define-constant TYPE_RESIDENTIAL "RESIDENTIAL")
(define-constant TYPE_COMMERCIAL "COMMERCIAL")
(define-constant TYPE_COMMUNITY "COMMUNITY")
(define-constant TYPE_UTILITY "UTILITY")

;; Contract owner (community administrator)
(define-constant CONTRACT_OWNER tx-sender)

;; Minimum installation capacity (in watts)
(define-constant MIN_CAPACITY u1000)

;; Maximum installation capacity (in watts)
(define-constant MAX_CAPACITY u1000000)

;; Data structures

;; Solar installations registry
(define-map solar-installations
  { installation-id: (string-ascii 64) }
  {
    owner: principal,
    location: (string-utf8 200),
    capacity-watts: uint,
    installation-type: (string-ascii 20),
    status: (string-ascii 20),
    installation-date: uint,
    last-maintenance: uint,
    total-production-kwh: uint,
    verified: bool,
    installer-id: (string-ascii 50)
  }
)

;; Installation owners mapping (for reverse lookup)
(define-map owner-installations
  principal
  {
    installation-ids: (list 10 (string-ascii 64)),
    total-capacity: uint,
    total-installations: uint
  }
)

;; Daily production tracking
(define-map daily-production
  { installation-id: (string-ascii 64), date: uint }
  {
    production-kwh: uint,
    peak-production: uint,
    hours-online: uint,
    efficiency-rating: uint
  }
)

;; Certified installers registry
(define-map certified-installers
  (string-ascii 50)
  {
    name: (string-utf8 100),
    license-number: (string-ascii 50),
    certified: bool,
    installations-count: uint,
    rating: uint
  }
)

;; Community grid statistics
(define-data-var total-installations uint u0)
(define-data-var total-capacity-watts uint u0)
(define-data-var total-production-today uint u0)
(define-data-var active-installations uint u0)

;; Installation management functions

;; Register a new solar installation
(define-public (register-installation
    (installation-id (string-ascii 64))
    (location (string-utf8 200))
    (capacity-watts uint)
    (installation-type (string-ascii 20))
    (installer-id (string-ascii 50))
  )
  (let (
    (owner tx-sender)
    (existing-owner-data (default-to 
      { installation-ids: (list), total-capacity: u0, total-installations: u0 }
      (map-get? owner-installations owner)
    ))
  )
    ;; Validation checks
    (asserts! (is-none (map-get? solar-installations { installation-id: installation-id })) ERR_ALREADY_EXISTS)
    (asserts! (> (len installation-id) u0) ERR_INVALID_INPUT)
    (asserts! (> (len location) u0) ERR_INVALID_INPUT)
    (asserts! (>= capacity-watts MIN_CAPACITY) ERR_INSUFFICIENT_CAPACITY)
    (asserts! (<= capacity-watts MAX_CAPACITY) ERR_INVALID_INPUT)
    (asserts! (or (is-eq installation-type TYPE_RESIDENTIAL)
                  (or (is-eq installation-type TYPE_COMMERCIAL)
                      (or (is-eq installation-type TYPE_COMMUNITY)
                          (is-eq installation-type TYPE_UTILITY)))) ERR_INVALID_INPUT)
    
    ;; Verify installer certification
    (asserts! (is-some (map-get? certified-installers installer-id)) ERR_NOT_FOUND)
    
    ;; Register the installation
    (map-set solar-installations
      { installation-id: installation-id }
      {
        owner: owner,
        location: location,
        capacity-watts: capacity-watts,
        installation-type: installation-type,
        status: STATUS_PENDING,
        installation-date: stacks-block-height,
        last-maintenance: stacks-block-height,
        total-production-kwh: u0,
        verified: false,
        installer-id: installer-id
      }
    )
    
    ;; Update owner installations
    (map-set owner-installations
      owner
      {
        installation-ids: (unwrap! (as-max-len? 
          (append (get installation-ids existing-owner-data) installation-id) u10) ERR_INVALID_INPUT),
        total-capacity: (+ (get total-capacity existing-owner-data) capacity-watts),
        total-installations: (+ (get total-installations existing-owner-data) u1)
      }
    )
    
    ;; Update global statistics
    (var-set total-installations (+ (var-get total-installations) u1))
    (var-set total-capacity-watts (+ (var-get total-capacity-watts) capacity-watts))
    
    ;; Update installer statistics
    (map-set certified-installers
      installer-id
      (merge 
        (unwrap! (map-get? certified-installers installer-id) ERR_NOT_FOUND)
        { installations-count: (+ (get installations-count 
          (unwrap! (map-get? certified-installers installer-id) ERR_NOT_FOUND)) u1) }
      )
    )
    
    (ok "Solar installation registered successfully")
  )
)

;; Verify and activate an installation (admin only)
(define-public (verify-installation (installation-id (string-ascii 64)))
  (let (
    (installation (unwrap! (map-get? solar-installations { installation-id: installation-id }) ERR_NOT_FOUND))
  )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status installation) STATUS_PENDING) ERR_INVALID_INPUT)
    
    (map-set solar-installations
      { installation-id: installation-id }
      (merge installation {
        verified: true,
        status: STATUS_ACTIVE
      })
    )
    
    (var-set active-installations (+ (var-get active-installations) u1))
    
    (ok "Installation verified and activated")
  )
)

;; Update installation status
(define-public (update-installation-status 
    (installation-id (string-ascii 64))
    (new-status (string-ascii 20))
  )
  (let (
    (installation (unwrap! (map-get? solar-installations { installation-id: installation-id }) ERR_NOT_FOUND))
  )
    ;; Only owner or admin can update status
    (asserts! (or (is-eq tx-sender (get owner installation))
                  (is-eq tx-sender CONTRACT_OWNER)) ERR_UNAUTHORIZED)
    
    ;; Validate status
    (asserts! (or (is-eq new-status STATUS_ACTIVE)
                  (or (is-eq new-status STATUS_MAINTENANCE)
                      (or (is-eq new-status STATUS_OFFLINE)
                          (is-eq new-status STATUS_DECOMMISSIONED)))) ERR_INVALID_INPUT)
    
    ;; Update active installations counter
    (if (and (is-eq (get status installation) STATUS_ACTIVE)
             (not (is-eq new-status STATUS_ACTIVE)))
        (var-set active-installations (- (var-get active-installations) u1))
        (if (and (not (is-eq (get status installation) STATUS_ACTIVE))
                 (is-eq new-status STATUS_ACTIVE))
            (var-set active-installations (+ (var-get active-installations) u1))
            true
        )
    )
    
    (map-set solar-installations
      { installation-id: installation-id }
      (merge installation {
        status: new-status,
        last-maintenance: (if (is-eq new-status STATUS_MAINTENANCE)
                             stacks-block-height
                             (get last-maintenance installation))
      })
    )
    
    (ok "Installation status updated")
  )
)

;; Record daily production data
(define-public (record-production
    (installation-id (string-ascii 64))
    (date uint)
    (production-kwh uint)
    (peak-production uint)
    (hours-online uint)
  )
  (let (
    (installation (unwrap! (map-get? solar-installations { installation-id: installation-id }) ERR_NOT_FOUND))
    (efficiency-rating (if (> (get capacity-watts installation) u0)
                          (/ (* production-kwh u100) (get capacity-watts installation))
                          u0))
  )
    ;; Only installation owner can record production
    (asserts! (is-eq tx-sender (get owner installation)) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status installation) STATUS_ACTIVE) ERR_INSTALLATION_OFFLINE)
    (asserts! (<= hours-online u24) ERR_INVALID_INPUT)
    
    ;; Record daily production
    (map-set daily-production
      { installation-id: installation-id, date: date }
      {
        production-kwh: production-kwh,
        peak-production: peak-production,
        hours-online: hours-online,
        efficiency-rating: efficiency-rating
      }
    )
    
    ;; Update installation total production
    (map-set solar-installations
      { installation-id: installation-id }
      (merge installation {
        total-production-kwh: (+ (get total-production-kwh installation) production-kwh)
      })
    )
    
    ;; Update community total production
    (var-set total-production-today (+ (var-get total-production-today) production-kwh))
    
    (ok "Production data recorded successfully")
  )
)

;; Register a certified installer
(define-public (register-installer
    (installer-id (string-ascii 50))
    (name (string-utf8 100))
    (license-number (string-ascii 50))
  )
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (is-none (map-get? certified-installers installer-id)) ERR_ALREADY_EXISTS)
    (asserts! (> (len installer-id) u0) ERR_INVALID_INPUT)
    (asserts! (> (len name) u0) ERR_INVALID_INPUT)
    (asserts! (> (len license-number) u0) ERR_INVALID_INPUT)
    
    (map-set certified-installers
      installer-id
      {
        name: name,
        license-number: license-number,
        certified: true,
        installations-count: u0,
        rating: u100
      }
    )
    
    (ok "Installer registered and certified")
  )
)

;; Read-only functions

;; Get installation details
(define-read-only (get-installation (installation-id (string-ascii 64)))
  (map-get? solar-installations { installation-id: installation-id })
)

;; Get owner installations
(define-read-only (get-owner-installations (owner principal))
  (map-get? owner-installations owner)
)

;; Get daily production data
(define-read-only (get-daily-production (installation-id (string-ascii 64)) (date uint))
  (map-get? daily-production { installation-id: installation-id, date: date })
)

;; Get installer information
(define-read-only (get-installer-info (installer-id (string-ascii 50)))
  (map-get? certified-installers installer-id)
)

;; Check if installation is active
(define-read-only (is-installation-active (installation-id (string-ascii 64)))
  (match (get-installation installation-id)
    some-installation (and (get verified some-installation)
                          (is-eq (get status some-installation) STATUS_ACTIVE))
    false
  )
)

;; Get community grid statistics
(define-read-only (get-grid-stats)
  {
    total-installations: (var-get total-installations),
    total-capacity-watts: (var-get total-capacity-watts),
    total-production-today: (var-get total-production-today),
    active-installations: (var-get active-installations)
  }
)

;; Calculate installation performance score
(define-read-only (get-performance-score (installation-id (string-ascii 64)) (days uint))
  (match (get-installation installation-id)
    some-installation (
      let (
        (capacity (get capacity-watts some-installation))
        (total-production (get total-production-kwh some-installation))
        (expected-production (* capacity days u8)) ;; Assuming 8 hours average sun per day
        (efficiency (if (> expected-production u0)
                       (/ (* total-production u100) expected-production)
                       u0))
      )
      (some efficiency)
    )
    none
  )
)
