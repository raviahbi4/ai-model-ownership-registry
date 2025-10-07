;; AI Model Ownership Registry - Model Registry Contract
;; Smart contract to register AI models with metadata and ownership details

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_MODEL_NOT_FOUND (err u101))
(define-constant ERR_MODEL_ALREADY_EXISTS (err u102))
(define-constant ERR_INVALID_MODEL_ID (err u103))
(define-constant ERR_INVALID_METADATA (err u104))
(define-constant ERR_TRANSFER_FAILED (err u105))
(define-constant ERR_INSUFFICIENT_BALANCE (err u106))
(define-constant MODEL_REGISTRATION_FEE u1000000) ;; 1 STX in micro-STX
(define-constant MAX_MODEL_NAME_LENGTH u100)
(define-constant MAX_DESCRIPTION_LENGTH u500)
(define-constant MAX_VERSION_LENGTH u20)

;; Data Variables
(define-data-var next-model-id uint u1)
(define-data-var total-registered-models uint u0)
(define-data-var contract-balance uint u0)
(define-data-var registration-enabled bool true)

;; Data Maps
(define-map models
  { model-id: uint }
  {
    owner: principal,
    name: (string-ascii 100),
    description: (string-ascii 500),
    version: (string-ascii 20),
    model-hash: (buff 32),
    metadata-uri: (string-ascii 200),
    created-at: uint,
    updated-at: uint,
    is-active: bool,
    license-type: (string-ascii 50),
    training-data-hash: (buff 32),
    performance-metrics: (string-ascii 200)
  }
)

(define-map model-ownership-history
  { model-id: uint, transfer-id: uint }
  {
    from: principal,
    to: principal,
    transferred-at: uint,
    reason: (string-ascii 100)
  }
)

(define-map user-models
  { owner: principal }
  { model-count: uint, model-ids: (list 100 uint) }
)

(define-map model-names-to-ids
  { name-hash: (buff 32) }
  { model-id: uint }
)

(define-map model-verification
  { model-id: uint }
  {
    is-verified: bool,
    verified-by: (optional principal),
    verified-at: (optional uint),
    verification-notes: (optional (string-ascii 200))
  }
)

(define-map model-statistics
  { model-id: uint }
  {
    download-count: uint,
    usage-count: uint,
    last-accessed: uint,
    total-revenue: uint
  }
)

;; Public Functions

;; Register a new AI model
(define-public (register-model
  (name (string-ascii 100))
  (description (string-ascii 500))
  (version (string-ascii 20))
  (model-hash (buff 32))
  (metadata-uri (string-ascii 200))
  (license-type (string-ascii 50))
  (training-data-hash (buff 32))
  (performance-metrics (string-ascii 200))
)
  (let
    (
      (current-model-id (var-get next-model-id))
      (name-hash (sha256 (concat (unwrap-panic (to-consensus-buff? name)) (unwrap-panic (to-consensus-buff? tx-sender)))))
    )
    (asserts! (var-get registration-enabled) ERR_UNAUTHORIZED)
    (asserts! (> (len name) u0) ERR_INVALID_METADATA)
    (asserts! (<= (len name) MAX_MODEL_NAME_LENGTH) ERR_INVALID_METADATA)
    (asserts! (> (len description) u0) ERR_INVALID_METADATA)
    (asserts! (<= (len description) MAX_DESCRIPTION_LENGTH) ERR_INVALID_METADATA)
    (asserts! (> (len version) u0) ERR_INVALID_METADATA)
    (asserts! (is-none (map-get? model-names-to-ids { name-hash: name-hash })) ERR_MODEL_ALREADY_EXISTS)
    
    ;; Transfer registration fee
    (try! (stx-transfer? MODEL_REGISTRATION_FEE tx-sender (as-contract tx-sender)))
    
    ;; Create model record
    (map-set models
      { model-id: current-model-id }
      {
        owner: tx-sender,
        name: name,
        description: description,
        version: version,
        model-hash: model-hash,
        metadata-uri: metadata-uri,
        created-at: stacks-block-height,
        updated-at: stacks-block-height,
        is-active: true,
        license-type: license-type,
        training-data-hash: training-data-hash,
        performance-metrics: performance-metrics
      }
    )
    
    ;; Map name to model ID
    (map-set model-names-to-ids { name-hash: name-hash } { model-id: current-model-id })
    
    ;; Initialize verification status
    (map-set model-verification
      { model-id: current-model-id }
      {
        is-verified: false,
        verified-by: none,
        verified-at: none,
        verification-notes: none
      }
    )
    
    ;; Initialize statistics
    (map-set model-statistics
      { model-id: current-model-id }
      {
        download-count: u0,
        usage-count: u0,
        last-accessed: stacks-block-height,
        total-revenue: u0
      }
    )
    
    ;; Update user models
    (let
      (
        (current-user-models (default-to { model-count: u0, model-ids: (list) } 
                                       (map-get? user-models { owner: tx-sender })))
      )
      (map-set user-models
        { owner: tx-sender }
        {
          model-count: (+ (get model-count current-user-models) u1),
          model-ids: (unwrap-panic (as-max-len? 
                       (append (get model-ids current-user-models) current-model-id) u100))
        }
      )
    )
    
    ;; Update contract state
    (var-set next-model-id (+ current-model-id u1))
    (var-set total-registered-models (+ (var-get total-registered-models) u1))
    (var-set contract-balance (+ (var-get contract-balance) MODEL_REGISTRATION_FEE))
    
    (ok current-model-id)
  )
)

;; Transfer model ownership
(define-public (transfer-model-ownership (model-id uint) (new-owner principal))
  (let
    (
      (model-data (unwrap! (map-get? models { model-id: model-id }) ERR_MODEL_NOT_FOUND))
      (current-owner (get owner model-data))
    )
    (asserts! (is-eq tx-sender current-owner) ERR_UNAUTHORIZED)
    (asserts! (not (is-eq current-owner new-owner)) ERR_INVALID_MODEL_ID)
    
    ;; Update model ownership
    (map-set models
      { model-id: model-id }
      (merge model-data { owner: new-owner, updated-at: stacks-block-height })
    )
    
    ;; Record ownership history
    (let
      (
        (transfer-count (get-transfer-count-for-model model-id))
      )
      (map-set model-ownership-history
        { model-id: model-id, transfer-id: transfer-count }
        {
          from: current-owner,
          to: new-owner,
          transferred-at: stacks-block-height,
          reason: "Manual Transfer"
        }
      )
    )
    
    ;; Update user model lists
    (unwrap-panic (remove-model-from-user current-owner model-id))
    (unwrap-panic (add-model-to-user new-owner model-id))
    
    (ok true)
  )
)

;; Update model metadata
(define-public (update-model-metadata
  (model-id uint)
  (description (string-ascii 500))
  (version (string-ascii 20))
  (metadata-uri (string-ascii 200))
  (performance-metrics (string-ascii 200))
)
  (let
    (
      (model-data (unwrap! (map-get? models { model-id: model-id }) ERR_MODEL_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender (get owner model-data)) ERR_UNAUTHORIZED)
    (asserts! (> (len description) u0) ERR_INVALID_METADATA)
    (asserts! (<= (len description) MAX_DESCRIPTION_LENGTH) ERR_INVALID_METADATA)
    
    (map-set models
      { model-id: model-id }
      (merge model-data {
        description: description,
        version: version,
        metadata-uri: metadata-uri,
        performance-metrics: performance-metrics,
        updated-at: stacks-block-height
      })
    )
    
    (ok true)
  )
)

;; Toggle model active status
(define-public (toggle-model-status (model-id uint))
  (let
    (
      (model-data (unwrap! (map-get? models { model-id: model-id }) ERR_MODEL_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender (get owner model-data)) ERR_UNAUTHORIZED)
    
    (map-set models
      { model-id: model-id }
      (merge model-data {
        is-active: (not (get is-active model-data)),
        updated-at: stacks-block-height
      })
    )
    
    (ok (not (get is-active model-data)))
  )
)

;; Admin function to verify model
(define-public (verify-model (model-id uint) (notes (string-ascii 200)))
  (let
    (
      (model-data (unwrap! (map-get? models { model-id: model-id }) ERR_MODEL_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    
    (map-set model-verification
      { model-id: model-id }
      {
        is-verified: true,
        verified-by: (some tx-sender),
        verified-at: (some stacks-block-height),
        verification-notes: (some notes)
      }
    )
    
    (ok true)
  )
)

;; Record model usage
(define-public (record-model-usage (model-id uint))
  (let
    (
      (model-data (unwrap! (map-get? models { model-id: model-id }) ERR_MODEL_NOT_FOUND))
      (stats (default-to 
               { download-count: u0, usage-count: u0, last-accessed: u0, total-revenue: u0 }
               (map-get? model-statistics { model-id: model-id })))
    )
    (asserts! (get is-active model-data) ERR_UNAUTHORIZED)
    
    (map-set model-statistics
      { model-id: model-id }
      (merge stats {
        usage-count: (+ (get usage-count stats) u1),
        last-accessed: stacks-block-height
      })
    )
    
    (ok true)
  )
)

;; Read-only Functions

;; Get model details
(define-read-only (get-model (model-id uint))
  (map-get? models { model-id: model-id })
)

;; Get model verification status
(define-read-only (get-model-verification (model-id uint))
  (map-get? model-verification { model-id: model-id })
)

;; Get model statistics
(define-read-only (get-model-statistics (model-id uint))
  (map-get? model-statistics { model-id: model-id })
)

;; Get models owned by a user
(define-read-only (get-user-models (owner principal))
  (map-get? user-models { owner: owner })
)

;; Check if model exists
(define-read-only (model-exists (model-id uint))
  (is-some (map-get? models { model-id: model-id }))
)

;; Get total registered models count
(define-read-only (get-total-registered-models)
  (var-get total-registered-models)
)

;; Get next available model ID
(define-read-only (get-next-model-id)
  (var-get next-model-id)
)

;; Get contract balance
(define-read-only (get-contract-balance)
  (var-get contract-balance)
)

;; Check if registration is enabled
(define-read-only (is-registration-enabled)
  (var-get registration-enabled)
)

;; Get model by name hash
(define-read-only (get-model-by-name-hash (name-hash (buff 32)))
  (map-get? model-names-to-ids { name-hash: name-hash })
)

;; Private Functions

;; Get transfer count for a model
(define-private (get-transfer-count-for-model (model-id uint))
  (let
    (
      (count u0)
    )
    ;; This is a simplified version - in production, you'd maintain a counter
    count
  )
)

;; Remove model from user's list
(define-private (remove-model-from-user (owner principal) (model-id uint))
  (let
    (
      (user-data (default-to { model-count: u0, model-ids: (list) }
                           (map-get? user-models { owner: owner })))
    )
    ;; Simplified removal - in production, you'd implement proper list removal
    (map-set user-models
      { owner: owner }
      {
        model-count: (if (> (get model-count user-data) u0) 
                        (- (get model-count user-data) u1) u0),
        model-ids: (get model-ids user-data) ;; Simplified - would filter out the model-id
      }
    )
    (ok true)
  )
)

;; Add model to user's list
(define-private (add-model-to-user (owner principal) (model-id uint))
  (let
    (
      (user-data (default-to { model-count: u0, model-ids: (list) }
                           (map-get? user-models { owner: owner })))
    )
    (map-set user-models
      { owner: owner }
      {
        model-count: (+ (get model-count user-data) u1),
        model-ids: (unwrap-panic (as-max-len? 
                     (append (get model-ids user-data) model-id) u100))
      }
    )
    (ok true)
  )
)

