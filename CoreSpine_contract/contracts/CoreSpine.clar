;; CoreSpine
;; Unified multi-industry tracking protocol that aggregates cross-sector
;; supply chain data into tokenized synthetic indices.
;; The canonical provenance spine.

;; ============================================================
;; CONSTANTS
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

(define-constant ERR-NOT-AUTHORIZED        (err u100))
(define-constant ERR-NOT-FOUND             (err u101))
(define-constant ERR-ALREADY-EXISTS        (err u102))
(define-constant ERR-INVALID-PARAMS        (err u103))
(define-constant ERR-SECTOR-INACTIVE       (err u104))
(define-constant ERR-INDEX-FROZEN          (err u105))
(define-constant ERR-INSUFFICIENT-STAKE    (err u106))
(define-constant ERR-EPOCH-NOT-CLOSED      (err u107))
(define-constant ERR-ALREADY-ATTESTED      (err u108))
(define-constant ERR-WEIGHT-OVERFLOW       (err u109))
(define-constant ERR-ZERO-VALUE            (err u110))
(define-constant ERR-EPOCH-CLOSED          (err u111))
(define-constant ERR-NOT-STAKED            (err u112))

;; Industry sector identifiers
(define-constant SECTOR-AGRICULTURE   u1)
(define-constant SECTOR-ENERGY        u2)
(define-constant SECTOR-LOGISTICS     u3)
(define-constant SECTOR-MANUFACTURING u4)
(define-constant SECTOR-PHARMA        u5)
(define-constant SECTOR-TECHNOLOGY    u6)
(define-constant SECTOR-FINANCE       u7)
(define-constant SECTOR-RETAIL        u8)

;; Index composite weights (basis points, sum must equal 10000)
(define-constant MAX-WEIGHT-BPS u10000)

;; Minimum stake required to register as a data provider (in uSTX)
(define-constant MIN-PROVIDER-STAKE u1000000)

;; Epoch length in blocks
(define-constant EPOCH-BLOCKS u144)

;; Maximum attestors per record
(define-constant MAX-ATTESTORS u10)

;; Slash rate for malicious attestation (basis points)
(define-constant SLASH-RATE-BPS u500)

;; ============================================================
;; DATA VARS
;; ============================================================

(define-data-var contract-paused    bool false)
(define-data-var current-epoch      uint u0)
(define-data-var epoch-start-block  uint stacks-block-height)
(define-data-var total-records      uint u0)
(define-data-var total-index-tokens uint u0)
(define-data-var treasury-balance   uint u0)

;; Global cumulative index score (fixed-point, 6 decimals)
(define-data-var global-spine-index uint u1000000)

;; Monotonically incrementing IDs
(define-data-var next-record-id    uint u1)
(define-data-var next-index-id     uint u1)
(define-data-var next-proposal-id  uint u1)

;; ============================================================
;; DATA MAPS
;; ============================================================

;; Registered administrators (multi-sig governance layer)
(define-map admins
  principal
  { active: bool, added-at: uint }
)

;; Data providers staking into the network
(define-map providers
  principal
  {
    stake-amount:      uint,
    sector:            uint,
    registered-at:     uint,
    active:            bool,
    slashed:           uint,
    records-submitted: uint
  }
)

;; Industry sectors registered on-chain
(define-map sectors
  uint  ;; sector-id
  {
    name:         (string-ascii 64),
    active:       bool,
    weight-bps:   uint,
    record-count: uint,
    last-updated: uint
  }
)

;; Supply chain provenance records
(define-map supply-records
  uint  ;; record-id
  {
    provider:          principal,
    sector:            uint,
    commodity:         (string-ascii 64),
    origin:            (string-ascii 128),
    destination:       (string-ascii 128),
    quantity:          uint,
    unit-price:        uint,   ;; in uSTX
    timestamp:         uint,
    epoch:             uint,
    attestation-count: uint,
    finalized:         bool,
    value-score:       uint    ;; computed weighted score (fixed-point 6 dec)
  }
)

;; Attestations: independent confirmation by other providers
(define-map attestations
  { record-id: uint, attestor: principal }
  {
    confirmed:   bool,
    attested-at: uint,
    confidence:  uint  ;; 1-100
  }
)

;; Synthetic index definitions (cross-sector composites)
(define-map synthetic-indices
  uint  ;; index-id
  {
    name:            (string-ascii 64),
    description:     (string-ascii 256),
    creator:         principal,
    created-at:      uint,
    frozen:          bool,
    token-supply:    uint,
    composite-score: uint,  ;; fixed-point 6 dec
    rebalance-epoch: uint
  }
)

;; Sector allocation weights inside each synthetic index
(define-map index-sector-weights
  { index-id: uint, sector-id: uint }
  { weight-bps: uint }
)

;; Index token holdings per user
(define-map index-token-balances
  { index-id: uint, holder: principal }
  { balance: uint }
)

;; Epoch snapshots - archival record of each epoch aggregate
(define-map epoch-snapshots
  uint  ;; epoch number
  {
    start-block:     uint,
    end-block:       uint,
    records-count:   uint,
    aggregate-value: uint,
    spine-index:     uint,
    closed:          bool
  }
)

;; Provider reputation scores
(define-map provider-reputation
  principal
  {
    total-submissions: uint,
    confirmed-count:   uint,
    rejected-count:    uint,
    reputation-score:  uint  ;; 0-1000
  }
)

;; Governance proposals for protocol changes
(define-map governance-proposals
  uint  ;; proposal-id
  {
    proposer:      principal,
    description:   (string-ascii 256),
    proposed-at:   uint,
    votes-for:     uint,
    votes-against: uint,
    executed:      bool,
    expires-at:    uint
  }
)

;; Individual governance votes
(define-map governance-votes
  { proposal-id: uint, voter: principal }
  { vote: bool, weight: uint }
)

;; ============================================================
;; PRIVATE HELPERS
;; ============================================================

(define-private (is-admin (who principal))
  (match (map-get? admins who)
    entry (get active entry)
    false
  )
)

(define-private (is-active-provider (who principal))
  (match (map-get? providers who)
    p (and (get active p) (>= (get stake-amount p) MIN-PROVIDER-STAKE))
    false
  )
)

(define-private (sector-exists-and-active (sector-id uint))
  (match (map-get? sectors sector-id)
    s (get active s)
    false
  )
)

(define-private (clamp-u1000 (v uint))
  (if (> v u1000) u1000 v)
)

;; Compute a normalised value score for a record:
;; score = (quantity * unit-price) / 1000000
(define-private (compute-value-score (quantity uint) (unit-price uint))
  (/ (* quantity unit-price) u1000000)
)

;; Weighted contribution of a sector score to the spine index
(define-private (sector-weighted-score (base-score uint) (weight-bps uint))
  (/ (* base-score weight-bps) MAX-WEIGHT-BPS)
)

;; Update provider reputation after an attestation outcome
(define-private (update-reputation (provider principal) (confirmed bool))
  (let (
    (current (default-to
      { total-submissions: u0,
        confirmed-count:   u0,
        rejected-count:    u0,
        reputation-score:  u500 }
      (map-get? provider-reputation provider)))
    (new-total (+ (get total-submissions current) u1))
    (new-conf  (if confirmed
                  (+ (get confirmed-count current) u1)
                  (get confirmed-count current)))
    (new-rej   (if confirmed
                  (get rejected-count current)
                  (+ (get rejected-count current) u1)))
    (new-score (if (> new-total u0)
                  (clamp-u1000 (* u1000 (/ new-conf new-total)))
                  u500))
  )
    (map-set provider-reputation provider
      { total-submissions: new-total,
        confirmed-count:   new-conf,
        rejected-count:    new-rej,
        reputation-score:  new-score })
    true
  )
)

;; ============================================================
;; ADMIN FUNCTIONS
;; ============================================================

(define-public (add-admin (new-admin principal))
  (begin
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-admin tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (map-get? admins new-admin)) ERR-ALREADY-EXISTS)
    (map-set admins new-admin { active: true, added-at: stacks-block-height })
    (ok true)
  )
)

(define-public (remove-admin (target principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (let ((entry (unwrap! (map-get? admins target) ERR-NOT-FOUND)))
      (map-set admins target (merge entry { active: false }))
      (ok true)
    )
  )
)

(define-public (set-paused (paused bool))
  (begin
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-admin tx-sender)) ERR-NOT-AUTHORIZED)
    (var-set contract-paused paused)
    (ok true)
  )
)

;; ============================================================
;; SECTOR MANAGEMENT
;; ============================================================

(define-public (register-sector
    (sector-id  uint)
    (name       (string-ascii 64))
    (weight-bps uint))
  (begin
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-admin tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (map-get? sectors sector-id)) ERR-ALREADY-EXISTS)
    (asserts! (<= weight-bps MAX-WEIGHT-BPS) ERR-WEIGHT-OVERFLOW)
    (asserts! (> (len name) u0) ERR-INVALID-PARAMS)
    (map-set sectors sector-id
      { name:         name,
        active:       true,
        weight-bps:   weight-bps,
        record-count: u0,
        last-updated: stacks-block-height })
    (ok true)
  )
)

(define-public (update-sector-weight (sector-id uint) (new-weight-bps uint))
  (begin
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-admin tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (<= new-weight-bps MAX-WEIGHT-BPS) ERR-WEIGHT-OVERFLOW)
    (let ((sector (unwrap! (map-get? sectors sector-id) ERR-NOT-FOUND)))
      (map-set sectors sector-id
        (merge sector { weight-bps: new-weight-bps,
                        last-updated: stacks-block-height }))
      (ok true)
    )
  )
)

(define-public (deactivate-sector (sector-id uint))
  (begin
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-admin tx-sender)) ERR-NOT-AUTHORIZED)
    (let ((sector (unwrap! (map-get? sectors sector-id) ERR-NOT-FOUND)))
      (map-set sectors sector-id
        (merge sector { active: false, last-updated: stacks-block-height }))
      (ok true)
    )
  )
)

;; ============================================================
;; PROVIDER REGISTRATION AND STAKING
;; ============================================================

(define-public (register-provider (sector-id uint))
  (begin
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (sector-exists-and-active sector-id) ERR-SECTOR-INACTIVE)
    (asserts! (is-none (map-get? providers tx-sender)) ERR-ALREADY-EXISTS)
    (try! (stx-transfer? MIN-PROVIDER-STAKE tx-sender (as-contract tx-sender)))
    (var-set treasury-balance (+ (var-get treasury-balance) MIN-PROVIDER-STAKE))
    (map-set providers tx-sender
      { stake-amount:      MIN-PROVIDER-STAKE,
        sector:            sector-id,
        registered-at:     stacks-block-height,
        active:            true,
        slashed:           u0,
        records-submitted: u0 })
    (map-set provider-reputation tx-sender
      { total-submissions: u0,
        confirmed-count:   u0,
        rejected-count:    u0,
        reputation-score:  u500 })
    (ok true)
  )
)

(define-public (increase-stake (additional-stake uint))
  (begin
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (> additional-stake u0) ERR-ZERO-VALUE)
    (let ((prov (unwrap! (map-get? providers tx-sender) ERR-NOT-FOUND)))
      (try! (stx-transfer? additional-stake tx-sender (as-contract tx-sender)))
      (var-set treasury-balance (+ (var-get treasury-balance) additional-stake))
      (let ((new-stake (+ (get stake-amount prov) additional-stake)))
        (map-set providers tx-sender (merge prov { stake-amount: new-stake }))
        (ok new-stake)
      )
    )
  )
)

(define-public (deactivate-provider (target principal))
  (begin
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-admin tx-sender)) ERR-NOT-AUTHORIZED)
    (let ((prov (unwrap! (map-get? providers target) ERR-NOT-FOUND)))
      (map-set providers target (merge prov { active: false }))
      (ok true)
    )
  )
)

;; Provider withdraws stake after deactivation
(define-public (withdraw-stake)
  (let ((prov (unwrap! (map-get? providers tx-sender) ERR-NOT-FOUND)))
    (asserts! (not (get active prov)) ERR-NOT-AUTHORIZED)
    (let ((refund (get stake-amount prov)))
      (asserts! (> refund u0) ERR-ZERO-VALUE)
      (map-set providers tx-sender (merge prov { stake-amount: u0 }))
      (var-set treasury-balance (- (var-get treasury-balance) refund))
      (try! (as-contract (stx-transfer? refund tx-sender tx-sender)))
      (ok refund)
    )
  )
)

;; ============================================================
;; SUPPLY CHAIN RECORD SUBMISSION
;; ============================================================

(define-public (submit-record
    (commodity   (string-ascii 64))
    (origin      (string-ascii 128))
    (destination (string-ascii 128))
    (quantity    uint)
    (unit-price  uint))
  (begin
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (is-active-provider tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (> quantity u0)           ERR-ZERO-VALUE)
    (asserts! (> unit-price u0)         ERR-ZERO-VALUE)
    (asserts! (> (len commodity) u0)    ERR-INVALID-PARAMS)
    (asserts! (> (len origin) u0)       ERR-INVALID-PARAMS)
    (asserts! (> (len destination) u0)  ERR-INVALID-PARAMS)
    (let (
      (prov      (unwrap! (map-get? providers tx-sender) ERR-NOT-FOUND))
      (sector-id (get sector prov))
      (record-id (var-get next-record-id))
      (epoch-num (var-get current-epoch))
      (v-score   (compute-value-score quantity unit-price))
    )
      (asserts! (sector-exists-and-active sector-id) ERR-SECTOR-INACTIVE)
      (map-set supply-records record-id
        { provider:          tx-sender,
          sector:            sector-id,
          commodity:         commodity,
          origin:            origin,
          destination:       destination,
          quantity:          quantity,
          unit-price:        unit-price,
          timestamp:         stacks-block-height,
          epoch:             epoch-num,
          attestation-count: u0,
          finalized:         false,
          value-score:       v-score })
      ;; Increment sector record count
      (let ((sec (unwrap! (map-get? sectors sector-id) ERR-NOT-FOUND)))
        (map-set sectors sector-id
          (merge sec { record-count: (+ (get record-count sec) u1),
                       last-updated: stacks-block-height }))
      )
      ;; Increment provider submission count
      (map-set providers tx-sender
        (merge prov { records-submitted: (+ (get records-submitted prov) u1) }))
      (var-set next-record-id (+ record-id u1))
      (var-set total-records  (+ (var-get total-records) u1))
      (ok record-id)
    )
  )
)

;; ============================================================
;; ATTESTATION
;; ============================================================

(define-public (attest-record (record-id uint) (confirmed bool) (confidence uint))
  (begin
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (is-active-provider tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (and (> confidence u0) (<= confidence u100)) ERR-INVALID-PARAMS)
    (let ((record (unwrap! (map-get? supply-records record-id) ERR-NOT-FOUND)))
      ;; Cannot self-attest
      (asserts! (not (is-eq (get provider record) tx-sender)) ERR-NOT-AUTHORIZED)
      (asserts! (not (get finalized record)) ERR-INDEX-FROZEN)
      (asserts! (< (get attestation-count record) MAX-ATTESTORS) ERR-INVALID-PARAMS)
      (asserts!
        (is-none (map-get? attestations { record-id: record-id, attestor: tx-sender }))
        ERR-ALREADY-ATTESTED)
      (map-set attestations
        { record-id: record-id, attestor: tx-sender }
        { confirmed: confirmed, attested-at: stacks-block-height, confidence: confidence })
      (map-set supply-records record-id
        (merge record { attestation-count: (+ (get attestation-count record) u1) }))
      ;; Update the original provider's reputation
      (update-reputation (get provider record) confirmed)
      (ok true)
    )
  )
)

;; Finalize a record once it has at least 3 attestations
(define-public (finalize-record (record-id uint))
  (begin
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
    (let ((record (unwrap! (map-get? supply-records record-id) ERR-NOT-FOUND)))
      (asserts! (not (get finalized record)) ERR-ALREADY-EXISTS)
      (asserts! (>= (get attestation-count record) u3) ERR-INVALID-PARAMS)
      (asserts!
        (or (is-eq tx-sender (get provider record))
            (is-admin tx-sender)
            (is-eq tx-sender CONTRACT-OWNER))
        ERR-NOT-AUTHORIZED)
      (map-set supply-records record-id (merge record { finalized: true }))
      (ok true)
    )
  )
)

;; ============================================================
;; SYNTHETIC INDEX MANAGEMENT
;; ============================================================

(define-public (create-index
    (name        (string-ascii 64))
    (description (string-ascii 256)))
  (begin
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-admin tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (> (len name) u0) ERR-INVALID-PARAMS)
    (let ((index-id (var-get next-index-id)))
      (map-set synthetic-indices index-id
        { name:            name,
          description:     description,
          creator:         tx-sender,
          created-at:      stacks-block-height,
          frozen:          false,
          token-supply:    u0,
          composite-score: u0,
          rebalance-epoch: (var-get current-epoch) })
      (var-set next-index-id (+ index-id u1))
      (ok index-id)
    )
  )
)

(define-public (set-index-sector-weight
    (index-id   uint)
    (sector-id  uint)
    (weight-bps uint))
  (begin
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-admin tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (<= weight-bps MAX-WEIGHT-BPS) ERR-WEIGHT-OVERFLOW)
    (let ((idx (unwrap! (map-get? synthetic-indices index-id) ERR-NOT-FOUND)))
      (asserts! (not (get frozen idx)) ERR-INDEX-FROZEN)
      (asserts! (sector-exists-and-active sector-id) ERR-SECTOR-INACTIVE)
      (map-set index-sector-weights
        { index-id: index-id, sector-id: sector-id }
        { weight-bps: weight-bps })
      (ok true)
    )
  )
)

(define-public (freeze-index (index-id uint))
  (begin
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-admin tx-sender)) ERR-NOT-AUTHORIZED)
    (let ((idx (unwrap! (map-get? synthetic-indices index-id) ERR-NOT-FOUND)))
      (map-set synthetic-indices index-id (merge idx { frozen: true }))
      (ok true)
    )
  )
)

;; Mint index tokens backed by STX collateral (1 uSTX : 1 token unit)
(define-public (mint-index-tokens (index-id uint) (amount uint))
  (begin
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (> amount u0) ERR-ZERO-VALUE)
    (let ((idx (unwrap! (map-get? synthetic-indices index-id) ERR-NOT-FOUND)))
      (asserts! (not (get frozen idx)) ERR-INDEX-FROZEN)
      (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
      (var-set treasury-balance (+ (var-get treasury-balance) amount))
      (let ((current-bal (default-to { balance: u0 }
                           (map-get? index-token-balances
                             { index-id: index-id, holder: tx-sender }))))
        (map-set index-token-balances
          { index-id: index-id, holder: tx-sender }
          { balance: (+ (get balance current-bal) amount) })
      )
      (map-set synthetic-indices index-id
        (merge idx { token-supply: (+ (get token-supply idx) amount) }))
      (var-set total-index-tokens (+ (var-get total-index-tokens) amount))
      (ok true)
    )
  )
)

;; Burn index tokens and redeem underlying STX collateral
(define-public (burn-index-tokens (index-id uint) (amount uint))
  (begin
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (> amount u0) ERR-ZERO-VALUE)
    (let (
      (idx (unwrap! (map-get? synthetic-indices index-id) ERR-NOT-FOUND))
      (holder-entry (unwrap!
                      (map-get? index-token-balances
                        { index-id: index-id, holder: tx-sender })
                      ERR-NOT-FOUND))
    )
      (asserts! (>= (get balance holder-entry) amount) ERR-INSUFFICIENT-STAKE)
      (map-set index-token-balances
        { index-id: index-id, holder: tx-sender }
        { balance: (- (get balance holder-entry) amount) })
      (map-set synthetic-indices index-id
        (merge idx { token-supply: (- (get token-supply idx) amount) }))
      (var-set total-index-tokens (- (var-get total-index-tokens) amount))
      (var-set treasury-balance   (- (var-get treasury-balance) amount))
      (try! (as-contract (stx-transfer? amount tx-sender tx-sender)))
      (ok amount)
    )
  )
)

;; Transfer index tokens between holders
(define-public (transfer-index-tokens
    (index-id  uint)
    (recipient principal)
    (amount    uint))
  (begin
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (> amount u0) ERR-ZERO-VALUE)
    (asserts! (not (is-eq tx-sender recipient)) ERR-INVALID-PARAMS)
    (let (
      (sender-entry (unwrap!
                      (map-get? index-token-balances
                        { index-id: index-id, holder: tx-sender })
                      ERR-NOT-FOUND))
    )
      (asserts! (>= (get balance sender-entry) amount) ERR-INSUFFICIENT-STAKE)
      (let (
        (recv-entry (default-to { balance: u0 }
                      (map-get? index-token-balances
                        { index-id: index-id, holder: recipient })))
      )
        (map-set index-token-balances
          { index-id: index-id, holder: tx-sender }
          { balance: (- (get balance sender-entry) amount) })
        (map-set index-token-balances
          { index-id: index-id, holder: recipient }
          { balance: (+ (get balance recv-entry) amount) })
        (ok true)
      )
    )
  )
)

;; ============================================================
;; EPOCH MANAGEMENT
;; ============================================================

(define-public (close-epoch)
  (begin
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-admin tx-sender)) ERR-NOT-AUTHORIZED)
    (let (
      (epoch-num   (var-get current-epoch))
      (start-block (var-get epoch-start-block))
      (cur-block   stacks-block-height)
    )
      (asserts! (>= (- cur-block start-block) EPOCH-BLOCKS) ERR-EPOCH-NOT-CLOSED)
      (map-set epoch-snapshots epoch-num
        { start-block:    start-block,
          end-block:      cur-block,
          records-count:  (var-get total-records),
          aggregate-value: u0,
          spine-index:    (var-get global-spine-index),
          closed:         true })
      (var-set current-epoch      (+ epoch-num u1))
      (var-set epoch-start-block  cur-block)
      (ok (+ epoch-num u1))
    )
  )
)

;; Admin-triggered spine index rebalance with new aggregated score
(define-public (rebalance-spine-index (new-score uint))
  (begin
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-admin tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (> new-score u0) ERR-ZERO-VALUE)
    (var-set global-spine-index new-score)
    (ok new-score)
  )
)

;; Update the composite score for a specific synthetic index
(define-public (update-index-composite-score (index-id uint) (new-score uint))
  (begin
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-admin tx-sender)) ERR-NOT-AUTHORIZED)
    (let ((idx (unwrap! (map-get? synthetic-indices index-id) ERR-NOT-FOUND)))
      (asserts! (not (get frozen idx)) ERR-INDEX-FROZEN)
      (map-set synthetic-indices index-id
        (merge idx { composite-score:  new-score,
                     rebalance-epoch:  (var-get current-epoch) }))
      (ok true)
    )
  )
)

;; ============================================================
;; GOVERNANCE
;; ============================================================

(define-public (submit-proposal (description (string-ascii 256)))
  (begin
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
    (asserts!
      (or (is-admin tx-sender) (is-active-provider tx-sender))
      ERR-NOT-AUTHORIZED)
    (asserts! (> (len description) u0) ERR-INVALID-PARAMS)
    (let ((proposal-id (var-get next-proposal-id)))
      (map-set governance-proposals proposal-id
        { proposer:      tx-sender,
          description:   description,
          proposed-at:   stacks-block-height,
          votes-for:     u0,
          votes-against: u0,
          executed:      false,
          expires-at:    (+ stacks-block-height (* EPOCH-BLOCKS u7)) })
      (var-set next-proposal-id (+ proposal-id u1))
      (ok proposal-id)
    )
  )
)

(define-public (vote-on-proposal (proposal-id uint) (vote-for bool))
  (begin
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (is-active-provider tx-sender) ERR-NOT-AUTHORIZED)
    (let (
      (proposal (unwrap! (map-get? governance-proposals proposal-id) ERR-NOT-FOUND))
      (prov     (unwrap! (map-get? providers tx-sender) ERR-NOT-FOUND))
    )
      (asserts! (not (get executed proposal)) ERR-ALREADY-EXISTS)
      (asserts! (<= stacks-block-height (get expires-at proposal)) ERR-EPOCH-CLOSED)
      (asserts!
        (is-none (map-get? governance-votes
          { proposal-id: proposal-id, voter: tx-sender }))
        ERR-ALREADY-ATTESTED)
      (let ((vote-weight (/ (get stake-amount prov) MIN-PROVIDER-STAKE)))
        (map-set governance-votes
          { proposal-id: proposal-id, voter: tx-sender }
          { vote: vote-for, weight: vote-weight })
        (if vote-for
          (map-set governance-proposals proposal-id
            (merge proposal
              { votes-for: (+ (get votes-for proposal) vote-weight) }))
          (map-set governance-proposals proposal-id
            (merge proposal
              { votes-against: (+ (get votes-against proposal) vote-weight) }))
        )
        (ok vote-weight)
      )
    )
  )
)

(define-public (mark-proposal-executed (proposal-id uint))
  (begin
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-admin tx-sender)) ERR-NOT-AUTHORIZED)
    (let ((proposal (unwrap! (map-get? governance-proposals proposal-id) ERR-NOT-FOUND)))
      (asserts! (not (get executed proposal)) ERR-ALREADY-EXISTS)
      (asserts! (> (get votes-for proposal) (get votes-against proposal)) ERR-INVALID-PARAMS)
      (map-set governance-proposals proposal-id (merge proposal { executed: true }))
      (ok true)
    )
  )
)

;; ============================================================
;; SLASH / PENALTY
;; ============================================================

;; Slash a provider for fraudulent or malicious activity
(define-public (slash-provider (target principal) (reason (string-ascii 128)))
  (begin
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-admin tx-sender)) ERR-NOT-AUTHORIZED)
    (let ((prov (unwrap! (map-get? providers target) ERR-NOT-FOUND)))
      (asserts! (get active prov) ERR-NOT-FOUND)
      (let (
        (slash-amount (/ (* (get stake-amount prov) SLASH-RATE-BPS) MAX-WEIGHT-BPS))
        (new-stake    (- (get stake-amount prov) slash-amount))
      )
        (map-set providers target
          (merge prov
            { stake-amount: new-stake,
              slashed:      (+ (get slashed prov) slash-amount),
              active:       (>= new-stake MIN-PROVIDER-STAKE) }))
        ;; Slashed funds remain in treasury
        (ok slash-amount)
      )
    )
  )
)

;; ============================================================
;; READ-ONLY FUNCTIONS
;; ============================================================

(define-read-only (get-record (record-id uint))
  (map-get? supply-records record-id)
)

(define-read-only (get-provider (who principal))
  (map-get? providers who)
)

(define-read-only (get-sector (sector-id uint))
  (map-get? sectors sector-id)
)

(define-read-only (get-synthetic-index (index-id uint))
  (map-get? synthetic-indices index-id)
)

(define-read-only (get-index-token-balance (index-id uint) (holder principal))
  (default-to { balance: u0 }
    (map-get? index-token-balances { index-id: index-id, holder: holder }))
)

(define-read-only (get-attestation (record-id uint) (attestor principal))
  (map-get? attestations { record-id: record-id, attestor: attestor })
)

(define-read-only (get-epoch-snapshot (epoch-num uint))
  (map-get? epoch-snapshots epoch-num)
)

(define-read-only (get-provider-reputation (who principal))
  (map-get? provider-reputation who)
)

(define-read-only (get-governance-proposal (proposal-id uint))
  (map-get? governance-proposals proposal-id)
)

(define-read-only (get-governance-vote (proposal-id uint) (voter principal))
  (map-get? governance-votes { proposal-id: proposal-id, voter: voter })
)

(define-read-only (get-index-sector-weight (index-id uint) (sector-id uint))
  (map-get? index-sector-weights { index-id: index-id, sector-id: sector-id })
)

(define-read-only (get-global-spine-index)
  (var-get global-spine-index)
)

(define-read-only (get-current-epoch)
  (var-get current-epoch)
)

(define-read-only (get-total-records)
  (var-get total-records)
)

(define-read-only (get-total-index-tokens)
  (var-get total-index-tokens)
)

(define-read-only (get-treasury-balance)
  (var-get treasury-balance)
)

(define-read-only (get-contract-paused)
  (var-get contract-paused)
)

(define-read-only (is-provider-active (who principal))
  (is-active-provider who)
)

(define-read-only (is-admin-check (who principal))
  (is-admin who)
)

;; Compute weighted sector contribution at a given base score
(define-read-only (get-sector-weighted-contribution (sector-id uint) (base-score uint))
  (match (map-get? sectors sector-id)
    sec (if (get active sec)
          (some (sector-weighted-score base-score (get weight-bps sec)))
          none)
    none
  )
)

;; ============================================================
;; CONTRACT INITIALIZATION
;; ============================================================

;; Pre-register the eight canonical industry sectors.
;; Weights: 6 core sectors at 12.5% each (1250 bps),
;;          Finance + Retail at 6.25% each (625 bps).
;; Total = 6*1250 + 2*625 = 7500 + 1250 = 8750 bps reserved;
;; remaining 1250 bps available for future sectors via register-sector.
(begin
  (map-set sectors SECTOR-AGRICULTURE
    { name: "Agriculture",   active: true, weight-bps: u1250,
      record-count: u0, last-updated: stacks-block-height })
  (map-set sectors SECTOR-ENERGY
    { name: "Energy",        active: true, weight-bps: u1250,
      record-count: u0, last-updated: stacks-block-height })
  (map-set sectors SECTOR-LOGISTICS
    { name: "Logistics",     active: true, weight-bps: u1250,
      record-count: u0, last-updated: stacks-block-height })
  (map-set sectors SECTOR-MANUFACTURING
    { name: "Manufacturing", active: true, weight-bps: u1250,
      record-count: u0, last-updated: stacks-block-height })
  (map-set sectors SECTOR-PHARMA
    { name: "Pharma",        active: true, weight-bps: u1250,
      record-count: u0, last-updated: stacks-block-height })
  (map-set sectors SECTOR-TECHNOLOGY
    { name: "Technology",    active: true, weight-bps: u1250,
      record-count: u0, last-updated: stacks-block-height })
  (map-set sectors SECTOR-FINANCE
    { name: "Finance",       active: true, weight-bps: u625,
      record-count: u0, last-updated: stacks-block-height })
  (map-set sectors SECTOR-RETAIL
    { name: "Retail",        active: true, weight-bps: u625,
      record-count: u0, last-updated: stacks-block-height })
  (map-set admins CONTRACT-OWNER
    { active: true, added-at: stacks-block-height })
)
