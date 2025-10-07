;; AI Model Ownership Registry - License Contract
;; Smart contract to handle licensing, usage rights, and royalties for AI models

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_LICENSE_NOT_FOUND (err u201))
(define-constant ERR_INVALID_LICENSE (err u202))
(define-constant ERR_INSUFFICIENT_PAYMENT (err u203))
(define-constant ERR_LICENSE_EXPIRED (err u204))
(define-constant ERR_USAGE_LIMIT_EXCEEDED (err u205))
(define-constant ERR_INVALID_PERIOD (err u206))
(define-constant ERR_ROYALTY_DISTRIBUTION_FAILED (err u207))
(define-constant MIN_LICENSE_DURATION u1) ;; Minimum 1 block
(define-constant MAX_LICENSE_DURATION u52560000) ;; Approximately 100 years
(define-constant PLATFORM_FEE_RATE u250) ;; 2.5% in basis points (250/10000)
(define-constant MAX_ROYALTY_RATE u5000) ;; 50% max royalty rate

;; Data Variables
(define-data-var next-license-id uint u1)
(define-data-var total-licenses-created uint u0)
(define-data-var platform-fee-balance uint u0)
(define-data-var licensing-enabled bool true)

;; License Types
(define-constant LICENSE_TYPE_COMMERCIAL "commercial")
(define-constant LICENSE_TYPE_ACADEMIC "academic")
(define-constant LICENSE_TYPE_PERSONAL "personal")
(define-constant LICENSE_TYPE_ENTERPRISE "enterprise")

;; Data Maps
(define-map licenses
  { license-id: uint }
  {
    model-id: uint,
    licensor: principal,
    license-type: (string-ascii 20),
    price-per-use: uint,
    price-per-period: uint,
    usage-limit: uint,
    time-limit: uint,
    royalty-rate: uint,
    terms-hash: (buff 32),
    created-at: uint,
    is-active: bool,
    allowed-use-cases: (string-ascii 200),
    restrictions: (string-ascii 300)
  }
)

(define-map license-agreements
  { agreement-id: uint }
  {
    license-id: uint,
    licensee: principal,
    purchased-at: uint,
    expires-at: uint,
    usage-count: uint,
    amount-paid: uint,
    is-active: bool,
    payment-method: (string-ascii 20)
  }
)

(define-map royalty-distributions
  { distribution-id: uint }
  {
    license-id: uint,
    total-amount: uint,
    licensor-amount: uint,
    platform-fee: uint,
    distributed-at: uint,
    transaction-count: uint
  }
)

(define-map user-licenses
  { user: principal }
  { active-licenses: (list 50 uint), expired-licenses: (list 100 uint) }
)

(define-map model-licenses
  { model-id: uint }
  { license-ids: (list 20 uint), total-revenue: uint, usage-stats: uint }
)

(define-map license-usage-log
  { usage-id: uint }
  {
    agreement-id: uint,
    user: principal,
    used-at: uint,
    usage-type: (string-ascii 50),
    metadata: (string-ascii 200)
  }
)

(define-map payment-history
  { payment-id: uint }
  {
    from-user: principal,
    to-user: principal,
    amount: uint,
    license-id: uint,
    payment-type: (string-ascii 30),
    processed-at: uint
  }
)

;; Data Variables for IDs
(define-data-var next-agreement-id uint u1)
(define-data-var next-distribution-id uint u1)
(define-data-var next-usage-id uint u1)
(define-data-var next-payment-id uint u1)

;; Public Functions

;; Create a new license for a model
(define-public (create-license
  (model-id uint)
  (license-type (string-ascii 20))
  (price-per-use uint)
  (price-per-period uint)
  (usage-limit uint)
  (time-limit uint)
  (royalty-rate uint)
  (terms-hash (buff 32))
  (allowed-use-cases (string-ascii 200))
  (restrictions (string-ascii 300))
)
  (let
    (
      (current-license-id (var-get next-license-id))
    )
    (asserts! (var-get licensing-enabled) ERR_UNAUTHORIZED)
    (asserts! (<= royalty-rate MAX_ROYALTY_RATE) ERR_INVALID_LICENSE)
    (asserts! (or (> price-per-use u0) (> price-per-period u0)) ERR_INVALID_LICENSE)
    (asserts! (and (>= time-limit MIN_LICENSE_DURATION) (<= time-limit MAX_LICENSE_DURATION)) ERR_INVALID_PERIOD)
    
    ;; Create license record
    (map-set licenses
      { license-id: current-license-id }
      {
        model-id: model-id,
        licensor: tx-sender,
        license-type: license-type,
        price-per-use: price-per-use,
        price-per-period: price-per-period,
        usage-limit: usage-limit,
        time-limit: time-limit,
        royalty-rate: royalty-rate,
        terms-hash: terms-hash,
        created-at: stacks-block-height,
        is-active: true,
        allowed-use-cases: allowed-use-cases,
        restrictions: restrictions
      }
    )
    
    ;; Update model licenses
    (let
      (
        (model-license-data (default-to 
          { license-ids: (list), total-revenue: u0, usage-stats: u0 }
          (map-get? model-licenses { model-id: model-id })))
      )
      (map-set model-licenses
        { model-id: model-id }
        {
          license-ids: (unwrap-panic (as-max-len?
            (append (get license-ids model-license-data) current-license-id) u20)),
          total-revenue: (get total-revenue model-license-data),
          usage-stats: (get usage-stats model-license-data)
        }
      )
    )
    
    ;; Update contract state
    (var-set next-license-id (+ current-license-id u1))
    (var-set total-licenses-created (+ (var-get total-licenses-created) u1))
    
    (ok current-license-id)
  )
)

;; Purchase a license
(define-public (purchase-license (license-id uint) (payment-method (string-ascii 20)))
  (let
    (
      (license-data (unwrap! (map-get? licenses { license-id: license-id }) ERR_LICENSE_NOT_FOUND))
      (agreement-id (var-get next-agreement-id))
      (payment-amount (get price-per-period license-data))
      (platform-fee (/ (* payment-amount PLATFORM_FEE_RATE) u10000))
      (licensor-amount (- payment-amount platform-fee))
    )
    (asserts! (get is-active license-data) ERR_INVALID_LICENSE)
    (asserts! (> payment-amount u0) ERR_INSUFFICIENT_PAYMENT)
    
    ;; Transfer payment to licensor
    (try! (stx-transfer? licensor-amount tx-sender (get licensor license-data)))
    
    ;; Transfer platform fee to contract
    (try! (stx-transfer? platform-fee tx-sender (as-contract tx-sender)))
    
    ;; Create license agreement
    (map-set license-agreements
      { agreement-id: agreement-id }
      {
        license-id: license-id,
        licensee: tx-sender,
        purchased-at: stacks-block-height,
        expires-at: (+ stacks-block-height (get time-limit license-data)),
        usage-count: u0,
        amount-paid: payment-amount,
        is-active: true,
        payment-method: payment-method
      }
    )
    
    ;; Record payment
    (let
      (
        (payment-id (var-get next-payment-id))
      )
      (map-set payment-history
        { payment-id: payment-id }
        {
          from-user: tx-sender,
          to-user: (get licensor license-data),
          amount: payment-amount,
          license-id: license-id,
          payment-type: "license-purchase",
          processed-at: stacks-block-height
        }
      )
      (var-set next-payment-id (+ payment-id u1))
    )
    
    ;; Update user licenses
    (let
      (
        (user-license-data (default-to 
          { active-licenses: (list), expired-licenses: (list) }
          (map-get? user-licenses { user: tx-sender })))
      )
      (map-set user-licenses
        { user: tx-sender }
        {
          active-licenses: (unwrap-panic (as-max-len?
            (append (get active-licenses user-license-data) agreement-id) u50)),
          expired-licenses: (get expired-licenses user-license-data)
        }
      )
    )
    
    ;; Update contract state
    (var-set next-agreement-id (+ agreement-id u1))
    (var-set platform-fee-balance (+ (var-get platform-fee-balance) platform-fee))
    
    ;; Update model revenue
    (let
      (
        (model-data (default-to
          { license-ids: (list), total-revenue: u0, usage-stats: u0 }
          (map-get? model-licenses { model-id: (get model-id license-data) })))
      )
      (map-set model-licenses
        { model-id: (get model-id license-data) }
        (merge model-data {
          total-revenue: (+ (get total-revenue model-data) payment-amount)
        })
      )
    )
    
    (ok agreement-id)
  )
)

;; Record usage of a licensed model
(define-public (record-usage 
  (agreement-id uint) 
  (usage-type (string-ascii 50))
  (metadata (string-ascii 200))
)
  (let
    (
      (agreement-data (unwrap! (map-get? license-agreements { agreement-id: agreement-id }) ERR_LICENSE_NOT_FOUND))
      (license-data (unwrap! (map-get? licenses { license-id: (get license-id agreement-data) }) ERR_LICENSE_NOT_FOUND))
      (usage-id (var-get next-usage-id))
    )
    (asserts! (is-eq tx-sender (get licensee agreement-data)) ERR_UNAUTHORIZED)
    (asserts! (get is-active agreement-data) ERR_LICENSE_EXPIRED)
    (asserts! (< stacks-block-height (get expires-at agreement-data)) ERR_LICENSE_EXPIRED)
    (asserts! (< (get usage-count agreement-data) (get usage-limit license-data)) ERR_USAGE_LIMIT_EXCEEDED)
    
    ;; Record usage log
    (map-set license-usage-log
      { usage-id: usage-id }
      {
        agreement-id: agreement-id,
        user: tx-sender,
        used-at: stacks-block-height,
        usage-type: usage-type,
        metadata: metadata
      }
    )
    
    ;; Update agreement usage count
    (map-set license-agreements
      { agreement-id: agreement-id }
      (merge agreement-data {
        usage-count: (+ (get usage-count agreement-data) u1)
      })
    )
    
    ;; Update model usage stats
    (let
      (
        (model-data (default-to
          { license-ids: (list), total-revenue: u0, usage-stats: u0 }
          (map-get? model-licenses { model-id: (get model-id license-data) })))
      )
      (map-set model-licenses
        { model-id: (get model-id license-data) }
        (merge model-data {
          usage-stats: (+ (get usage-stats model-data) u1)
        })
      )
    )
    
    ;; Update contract state
    (var-set next-usage-id (+ usage-id u1))
    
    (ok usage-id)
  )
)

;; Update license terms
(define-public (update-license
  (license-id uint)
  (price-per-use uint)
  (price-per-period uint)
  (usage-limit uint)
  (allowed-use-cases (string-ascii 200))
  (restrictions (string-ascii 300))
)
  (let
    (
      (license-data (unwrap! (map-get? licenses { license-id: license-id }) ERR_LICENSE_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender (get licensor license-data)) ERR_UNAUTHORIZED)
    (asserts! (or (> price-per-use u0) (> price-per-period u0)) ERR_INVALID_LICENSE)
    
    (map-set licenses
      { license-id: license-id }
      (merge license-data {
        price-per-use: price-per-use,
        price-per-period: price-per-period,
        usage-limit: usage-limit,
        allowed-use-cases: allowed-use-cases,
        restrictions: restrictions
      })
    )
    
    (ok true)
  )
)

;; Toggle license status
(define-public (toggle-license-status (license-id uint))
  (let
    (
      (license-data (unwrap! (map-get? licenses { license-id: license-id }) ERR_LICENSE_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender (get licensor license-data)) ERR_UNAUTHORIZED)
    
    (map-set licenses
      { license-id: license-id }
      (merge license-data {
        is-active: (not (get is-active license-data))
      })
    )
    
    (ok (not (get is-active license-data)))
  )
)

;; Distribute royalties
(define-public (distribute-royalties (license-id uint) (total-revenue uint))
  (let
    (
      (license-data (unwrap! (map-get? licenses { license-id: license-id }) ERR_LICENSE_NOT_FOUND))
      (royalty-amount (/ (* total-revenue (get royalty-rate license-data)) u10000))
      (distribution-id (var-get next-distribution-id))
    )
    (asserts! (> total-revenue u0) ERR_INVALID_LICENSE)
    
    ;; Transfer royalty to licensor
    (try! (stx-transfer? royalty-amount tx-sender (get licensor license-data)))
    
    ;; Record distribution
    (map-set royalty-distributions
      { distribution-id: distribution-id }
      {
        license-id: license-id,
        total-amount: total-revenue,
        licensor-amount: royalty-amount,
        platform-fee: (- total-revenue royalty-amount),
        distributed-at: stacks-block-height,
        transaction-count: u1
      }
    )
    
    ;; Update contract state
    (var-set next-distribution-id (+ distribution-id u1))
    
    (ok distribution-id)
  )
)

;; Read-only Functions

;; Get license details
(define-read-only (get-license (license-id uint))
  (map-get? licenses { license-id: license-id })
)

;; Get license agreement details
(define-read-only (get-license-agreement (agreement-id uint))
  (map-get? license-agreements { agreement-id: agreement-id })
)

;; Get user licenses
(define-read-only (get-user-licenses (user principal))
  (map-get? user-licenses { user: user })
)

;; Get model licenses
(define-read-only (get-model-licenses (model-id uint))
  (map-get? model-licenses { model-id: model-id })
)

;; Get usage log entry
(define-read-only (get-usage-log (usage-id uint))
  (map-get? license-usage-log { usage-id: usage-id })
)

;; Get payment history
(define-read-only (get-payment-history (payment-id uint))
  (map-get? payment-history { payment-id: payment-id })
)

;; Get royalty distribution
(define-read-only (get-royalty-distribution (distribution-id uint))
  (map-get? royalty-distributions { distribution-id: distribution-id })
)

;; Check if license is active and valid
(define-read-only (is-license-valid (agreement-id uint))
  (match (map-get? license-agreements { agreement-id: agreement-id })
    agreement-data
      (and 
        (get is-active agreement-data)
        (> (get expires-at agreement-data) stacks-block-height)
      )
    false
  )
)

;; Get total licenses created
(define-read-only (get-total-licenses-created)
  (var-get total-licenses-created)
)

;; Get platform fee balance
(define-read-only (get-platform-fee-balance)
  (var-get platform-fee-balance)
)

;; Check if licensing is enabled
(define-read-only (is-licensing-enabled)
  (var-get licensing-enabled)
)

;; Get next license ID
(define-read-only (get-next-license-id)
  (var-get next-license-id)
)

;; Get license usage count for agreement
(define-read-only (get-license-usage-count (agreement-id uint))
  (match (map-get? license-agreements { agreement-id: agreement-id })
    agreement-data (get usage-count agreement-data)
    u0
  )
)

;; Private Functions

;; Calculate platform fee
(define-private (calculate-platform-fee (amount uint))
  (/ (* amount PLATFORM_FEE_RATE) u10000)
)

;; Validate license terms
(define-private (validate-license-terms 
  (price-per-use uint)
  (price-per-period uint)
  (usage-limit uint)
  (time-limit uint)
)
  (and
    (or (> price-per-use u0) (> price-per-period u0))
    (> usage-limit u0)
    (and (>= time-limit MIN_LICENSE_DURATION) (<= time-limit MAX_LICENSE_DURATION))
  )
)

;; Check if user can use license
(define-private (can-use-license (agreement-id uint) (user principal))
  (match (map-get? license-agreements { agreement-id: agreement-id })
    agreement-data
      (and
        (is-eq user (get licensee agreement-data))
        (get is-active agreement-data)
        (> (get expires-at agreement-data) stacks-block-height)
      )
    false
  )
)

