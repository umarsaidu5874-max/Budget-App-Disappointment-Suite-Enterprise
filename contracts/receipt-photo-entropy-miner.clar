;; title: receipt-photo-entropy-miner
;; version: 1.0.0
;; summary: Attempts OCR on crumpled receipts stored in 14 different clouds
;; description: This contract manages receipt data, metadata extraction, and multi-source
;;              storage tracking for comprehensive expense documentation. It handles receipt
;;              verification, categorization, and maintains integrity across multiple cloud providers.

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-already-exists (err u202))
(define-constant err-unauthorized (err u203))
(define-constant err-invalid-input (err u204))
(define-constant err-invalid-amount (err u205))
(define-constant err-storage-limit (err u206))
(define-constant max-storage-locations u14)
(define-constant max-receipt-amount u1000000000) ;; 1 billion micro-units

;; Data Variables
(define-data-var receipt-counter uint u0)
(define-data-var total-expenses uint u0)
(define-data-var verification-counter uint u0)

;; Data Maps
(define-map receipts
  { receipt-id: (string-ascii 50) }
  {
    owner: principal,
    amount: uint,
    category: (string-ascii 50),
    description: (string-ascii 200),
    merchant: (string-ascii 100),
    timestamp: uint,
    verified: bool,
    storage-count: uint,
    ocr-processed: bool,
    hash: (buff 32)
  }
)

(define-map receipt-storage-locations
  { receipt-id: (string-ascii 50), location-index: uint }
  {
    cloud-provider: (string-ascii 50),
    storage-url: (string-ascii 200),
    uploaded-at: uint,
    accessible: bool
  }
)

(define-map user-receipts
  { user: principal, index: uint }
  { receipt-id: (string-ascii 50) }
)

(define-map user-receipt-count
  { user: principal }
  { count: uint }
)

(define-map receipt-categories
  { category: (string-ascii 50) }
  {
    total-amount: uint,
    receipt-count: uint,
    created-by: principal
  }
)

(define-map receipt-verifications
  { verification-id: uint }
  {
    receipt-id: (string-ascii 50),
    verifier: principal,
    verified-at: uint,
    verification-notes: (string-ascii 200),
    approved: bool
  }
)

(define-map ocr-results
  { receipt-id: (string-ascii 50) }
  {
    extracted-text: (string-ascii 500),
    confidence-score: uint,
    processed-at: uint,
    processor: (string-ascii 50)
  }
)

(define-map receipt-metadata
  { receipt-id: (string-ascii 50) }
  {
    file-size: uint,
    file-format: (string-ascii 20),
    image-width: uint,
    image-height: uint,
    created-at: uint
  }
)

;; Private Functions
(define-private (is-receipt-owner (receipt-id (string-ascii 50)) (user principal))
  (match (map-get? receipts { receipt-id: receipt-id })
    receipt-data (is-eq (get owner receipt-data) user)
    false
  )
)

(define-private (validate-amount (amount uint))
  (and (> amount u0) (<= amount max-receipt-amount))
)

(define-private (calculate-hash (receipt-id (string-ascii 50)) (amount uint) (timestamp uint))
  ;; Simplified hash calculation for demo
  (sha256 (concat (concat (unwrap-panic (as-max-len? (unwrap-panic (to-consensus-buff? receipt-id)) u32)) 
                          (unwrap-panic (as-max-len? (unwrap-panic (to-consensus-buff? amount)) u32)))
                  (unwrap-panic (as-max-len? (unwrap-panic (to-consensus-buff? timestamp)) u32))))
)

;; Public Functions
(define-public (submit-receipt 
    (receipt-id (string-ascii 50))
    (amount uint)
    (category (string-ascii 50))
    (description (string-ascii 200))
    (merchant (string-ascii 100)))
  (let
    (
      (current-block stacks-block-height)
      (receipt-hash (calculate-hash receipt-id amount current-block))
      (user-count (default-to { count: u0 } (map-get? user-receipt-count { user: tx-sender })))
    )
    (asserts! (is-none (map-get? receipts { receipt-id: receipt-id })) err-already-exists)
    (asserts! (validate-amount amount) err-invalid-amount)
    (asserts! (> (len category) u0) err-invalid-input)
    (asserts! (> (len merchant) u0) err-invalid-input)
    
    (map-set receipts
      { receipt-id: receipt-id }
      {
        owner: tx-sender,
        amount: amount,
        category: category,
        description: description,
        merchant: merchant,
        timestamp: current-block,
        verified: false,
        storage-count: u0,
        ocr-processed: false,
        hash: receipt-hash
      }
    )
    (map-set user-receipts
      { user: tx-sender, index: (get count user-count) }
      { receipt-id: receipt-id }
    )
    (map-set user-receipt-count
      { user: tx-sender }
      { count: (+ (get count user-count) u1) }
    )
    (var-set receipt-counter (+ (var-get receipt-counter) u1))
    (var-set total-expenses (+ (var-get total-expenses) amount))
    (unwrap! (update-category-stats category amount) err-invalid-input)
    (ok receipt-id)
  )
)

(define-public (add-storage-location
    (receipt-id (string-ascii 50))
    (cloud-provider (string-ascii 50))
    (storage-url (string-ascii 200)))
  (let
    (
      (receipt (unwrap! (map-get? receipts { receipt-id: receipt-id }) err-not-found))
      (current-storage-count (get storage-count receipt))
      (current-block stacks-block-height)
    )
    (asserts! (is-receipt-owner receipt-id tx-sender) err-unauthorized)
    (asserts! (< current-storage-count max-storage-locations) err-storage-limit)
    
    (map-set receipt-storage-locations
      { receipt-id: receipt-id, location-index: current-storage-count }
      {
        cloud-provider: cloud-provider,
        storage-url: storage-url,
        uploaded-at: current-block,
        accessible: true
      }
    )
    (map-set receipts
      { receipt-id: receipt-id }
      (merge receipt { storage-count: (+ current-storage-count u1) })
    )
    (ok true)
  )
)

(define-public (process-ocr
    (receipt-id (string-ascii 50))
    (extracted-text (string-ascii 500))
    (confidence-score uint)
    (processor (string-ascii 50)))
  (let
    (
      (receipt (unwrap! (map-get? receipts { receipt-id: receipt-id }) err-not-found))
      (current-block stacks-block-height)
    )
    (asserts! (is-receipt-owner receipt-id tx-sender) err-unauthorized)
    (asserts! (<= confidence-score u100) err-invalid-input)
    
    (map-set ocr-results
      { receipt-id: receipt-id }
      {
        extracted-text: extracted-text,
        confidence-score: confidence-score,
        processed-at: current-block,
        processor: processor
      }
    )
    (map-set receipts
      { receipt-id: receipt-id }
      (merge receipt { ocr-processed: true })
    )
    (ok true)
  )
)

(define-public (verify-receipt
    (receipt-id (string-ascii 50))
    (verification-notes (string-ascii 200))
    (approved bool))
  (let
    (
      (receipt (unwrap! (map-get? receipts { receipt-id: receipt-id }) err-not-found))
      (new-verification-id (+ (var-get verification-counter) u1))
      (current-block stacks-block-height)
    )
    (asserts! (not (is-receipt-owner receipt-id tx-sender)) err-unauthorized)
    
    (map-set receipt-verifications
      { verification-id: new-verification-id }
      {
        receipt-id: receipt-id,
        verifier: tx-sender,
        verified-at: current-block,
        verification-notes: verification-notes,
        approved: approved
      }
    )
    (if approved
      (map-set receipts
        { receipt-id: receipt-id }
        (merge receipt { verified: true })
      )
      true
    )
    (var-set verification-counter new-verification-id)
    (ok new-verification-id)
  )
)

(define-public (update-receipt-metadata
    (receipt-id (string-ascii 50))
    (file-size uint)
    (file-format (string-ascii 20))
    (image-width uint)
    (image-height uint))
  (let
    (
      (receipt (unwrap! (map-get? receipts { receipt-id: receipt-id }) err-not-found))
      (current-block stacks-block-height)
    )
    (asserts! (is-receipt-owner receipt-id tx-sender) err-unauthorized)
    
    (map-set receipt-metadata
      { receipt-id: receipt-id }
      {
        file-size: file-size,
        file-format: file-format,
        image-width: image-width,
        image-height: image-height,
        created-at: current-block
      }
    )
    (ok true)
  )
)

(define-public (update-storage-accessibility
    (receipt-id (string-ascii 50))
    (location-index uint)
    (accessible bool))
  (let
    (
      (receipt (unwrap! (map-get? receipts { receipt-id: receipt-id }) err-not-found))
      (storage-location (unwrap! (map-get? receipt-storage-locations 
                                   { receipt-id: receipt-id, location-index: location-index }) 
                                   err-not-found))
    )
    (asserts! (is-receipt-owner receipt-id tx-sender) err-unauthorized)
    
    (map-set receipt-storage-locations
      { receipt-id: receipt-id, location-index: location-index }
      (merge storage-location { accessible: accessible })
    )
    (ok true)
  )
)

(define-private (update-category-stats (category (string-ascii 50)) (amount uint))
  (let
    (
      (existing-stats (map-get? receipt-categories { category: category }))
    )
    (match existing-stats
      stats
        (begin
          (map-set receipt-categories
            { category: category }
            {
              total-amount: (+ (get total-amount stats) amount),
              receipt-count: (+ (get receipt-count stats) u1),
              created-by: (get created-by stats)
            }
          )
          (ok true)
        )
      (begin
        (map-set receipt-categories
          { category: category }
          {
            total-amount: amount,
            receipt-count: u1,
            created-by: tx-sender
          }
        )
        (ok true)
      )
    )
  )
)

;; Read-Only Functions
(define-read-only (get-receipt (receipt-id (string-ascii 50)))
  (ok (map-get? receipts { receipt-id: receipt-id }))
)

(define-read-only (get-storage-location (receipt-id (string-ascii 50)) (location-index uint))
  (ok (map-get? receipt-storage-locations { receipt-id: receipt-id, location-index: location-index }))
)

(define-read-only (get-ocr-result (receipt-id (string-ascii 50)))
  (ok (map-get? ocr-results { receipt-id: receipt-id }))
)

(define-read-only (get-receipt-metadata (receipt-id (string-ascii 50)))
  (ok (map-get? receipt-metadata { receipt-id: receipt-id }))
)

(define-read-only (get-verification (verification-id uint))
  (ok (map-get? receipt-verifications { verification-id: verification-id }))
)

(define-read-only (get-category-stats (category (string-ascii 50)))
  (ok (map-get? receipt-categories { category: category }))
)

(define-read-only (get-user-receipt (user principal) (index uint))
  (ok (map-get? user-receipts { user: user, index: index }))
)

(define-read-only (get-user-receipt-count (user principal))
  (match (map-get? user-receipt-count { user: user })
    count-data (ok (get count count-data))
    (ok u0)
  )
)

(define-read-only (get-receipt-count)
  (ok (var-get receipt-counter))
)

(define-read-only (get-total-expenses)
  (ok (var-get total-expenses))
)

(define-read-only (get-verification-count)
  (ok (var-get verification-counter))
)

(define-read-only (is-receipt-verified (receipt-id (string-ascii 50)))
  (match (map-get? receipts { receipt-id: receipt-id })
    receipt (ok (get verified receipt))
    err-not-found
  )
)

