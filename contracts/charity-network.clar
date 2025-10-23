;; charity-network
;; Manages charity fundraising, tracks fund allocation, verifies impact claims, and maintains transparency reports

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-not-found (err u102))
(define-constant err-insufficient-funds (err u103))
(define-constant err-already-withdrawn (err u104))
(define-constant err-campaign-inactive (err u105))

;; Campaign status
(define-constant status-active u1)
(define-constant status-funded u2)
(define-constant status-completed u3)

;; Data Variables
(define-data-var campaign-nonce uint u0)
(define-data-var charity-nonce uint u0)
(define-data-var total-donations uint u0)

;; Data Maps
(define-map charities
  uint
  {
    address: principal,
    name: (string-ascii 100),
    verified: bool,
    total-raised: uint,
    campaigns-created: uint
  }
)

(define-map campaigns
  uint
  {
    charity-id: uint,
    title: (string-ascii 100),
    description: (string-ascii 256),
    target-amount: uint,
    raised-amount: uint,
    status: uint,
    created-at: uint,
    withdrawn: bool
  }
)

(define-map donations
  { campaign-id: uint, donor: principal }
  {
    amount: uint,
    donated-at: uint
  }
)

(define-map impact-reports
  uint ;; campaign-id
  {
    evidence-hash: (buff 32),
    report: (string-ascii 256),
    submitted-at: uint
  }
)

;; Public Functions

(define-public (register-charity (name (string-ascii 100)))
  (let
    ((charity-id (var-get charity-nonce)))
    (map-set charities charity-id {
      address: tx-sender,
      name: name,
      verified: false,
      total-raised: u0,
      campaigns-created: u0
    })
    (var-set charity-nonce (+ charity-id u1))
    (ok charity-id)
  )
)

(define-public (verify-charity (charity-id uint))
  (let
    ((charity (unwrap! (map-get? charities charity-id) err-not-found)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set charities charity-id (merge charity { verified: true }))
    (ok true)
  )
)

(define-public (create-campaign
  (charity-id uint)
  (title (string-ascii 100))
  (description (string-ascii 256))
  (target-amount uint)
)
  (let
    (
      (charity (unwrap! (map-get? charities charity-id) err-not-found))
      (campaign-id (var-get campaign-nonce))
    )
    (asserts! (is-eq tx-sender (get address charity)) err-not-authorized)
    (asserts! (get verified charity) err-not-authorized)
    
    (map-set campaigns campaign-id {
      charity-id: charity-id,
      title: title,
      description: description,
      target-amount: target-amount,
      raised-amount: u0,
      status: status-active,
      created-at: block-height,
      withdrawn: false
    })
    
    (map-set charities charity-id
      (merge charity { campaigns-created: (+ (get campaigns-created charity) u1) })
    )
    
    (var-set campaign-nonce (+ campaign-id u1))
    (ok campaign-id)
  )
)

(define-public (donate (campaign-id uint) (amount uint))
  (let
    (
      (campaign (unwrap! (map-get? campaigns campaign-id) err-not-found))
      (charity (unwrap! (map-get? charities (get charity-id campaign)) err-not-found))
      (existing-donation (map-get? donations { campaign-id: campaign-id, donor: tx-sender }))
    )
    (asserts! (is-eq (get status campaign) status-active) err-campaign-inactive)
    
    ;; Transfer donation
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    ;; Update donation record
    (match existing-donation
      existing
        (map-set donations { campaign-id: campaign-id, donor: tx-sender }
          (merge existing { amount: (+ (get amount existing) amount) })
        )
      (map-set donations { campaign-id: campaign-id, donor: tx-sender } {
        amount: amount,
        donated-at: block-height
      })
    )
    
    ;; Update campaign
    (map-set campaigns campaign-id
      (merge campaign { raised-amount: (+ (get raised-amount campaign) amount) })
    )
    
    ;; Update charity stats
    (map-set charities (get charity-id campaign)
      (merge charity { total-raised: (+ (get total-raised charity) amount) })
    )
    
    (var-set total-donations (+ (var-get total-donations) amount))
    (ok true)
  )
)

(define-public (withdraw-funds (campaign-id uint))
  (let
    (
      (campaign (unwrap! (map-get? campaigns campaign-id) err-not-found))
      (charity (unwrap! (map-get? charities (get charity-id campaign)) err-not-found))
    )
    (asserts! (is-eq tx-sender (get address charity)) err-not-authorized)
    (asserts! (not (get withdrawn campaign)) err-already-withdrawn)
    (asserts! (> (get raised-amount campaign) u0) err-insufficient-funds)
    
    ;; Transfer funds to charity
    (try! (as-contract (stx-transfer? (get raised-amount campaign) tx-sender (get address charity))))
    
    (map-set campaigns campaign-id (merge campaign { withdrawn: true, status: status-funded }))
    (ok (get raised-amount campaign))
  )
)

(define-public (submit-impact-report
  (campaign-id uint)
  (evidence-hash (buff 32))
  (report (string-ascii 256))
)
  (let
    (
      (campaign (unwrap! (map-get? campaigns campaign-id) err-not-found))
      (charity (unwrap! (map-get? charities (get charity-id campaign)) err-not-found))
    )
    (asserts! (is-eq tx-sender (get address charity)) err-not-authorized)
    (asserts! (get withdrawn campaign) err-campaign-inactive)
    
    (map-set impact-reports campaign-id {
      evidence-hash: evidence-hash,
      report: report,
      submitted-at: block-height
    })
    
    (map-set campaigns campaign-id (merge campaign { status: status-completed }))
    (ok true)
  )
)

;; Read-Only Functions

(define-read-only (get-charity (charity-id uint))
  (ok (unwrap! (map-get? charities charity-id) err-not-found))
)

(define-read-only (get-campaign (campaign-id uint))
  (ok (unwrap! (map-get? campaigns campaign-id) err-not-found))
)

(define-read-only (get-donation (campaign-id uint) (donor principal))
  (ok (map-get? donations { campaign-id: campaign-id, donor: donor }))
)

(define-read-only (get-impact-report (campaign-id uint))
  (ok (map-get? impact-reports campaign-id))
)

(define-read-only (get-platform-stats)
  (ok {
    total-charities: (var-get charity-nonce),
    total-campaigns: (var-get campaign-nonce),
    total-donations: (var-get total-donations)
  })
)
