;; VR World DAO - Tokenized Virtual Reality Governance
;; A comprehensive DAO system for governing virtual reality worlds and metaverse spaces

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-OWNER-ONLY (err u100))
(define-constant ERR-NOT-AUTHORIZED (err u101))
(define-constant ERR-INSUFFICIENT-TOKENS (err u102))
(define-constant ERR-PROPOSAL-NOT-FOUND (err u103))
(define-constant ERR-VOTING-CLOSED (err u104))
(define-constant ERR-ALREADY-VOTED (err u105))
(define-constant ERR-WORLD-NOT-FOUND (err u106))
(define-constant ERR-INVALID-PROPOSAL-TYPE (err u107))
(define-constant ERR-PROPOSAL-ALREADY-EXECUTED (err u108))
(define-constant ERR-PROPOSAL-NOT-PASSED (err u109))
(define-constant ERR-INSUFFICIENT-VOTING-POWER (err u110))
(define-constant ERR-WORLD-ALREADY-EXISTS (err u111))
(define-constant ERR-INVALID-PARAMETERS (err u112))

;; Token Configuration
(define-constant TOKEN-NAME "VR Governance Token")
(define-constant TOKEN-SYMBOL "VRG")
(define-constant TOKEN-DECIMALS u6)
(define-constant INITIAL-SUPPLY u1000000000000) ;; 1M tokens with 6 decimals

;; Governance Configuration
(define-constant VOTING-PERIOD u1008) ;; ~1 week in blocks
(define-constant MINIMUM-PROPOSAL-THRESHOLD u1000000) ;; Min tokens to create proposal
(define-constant QUORUM-THRESHOLD u100000000) ;; Min voting power for valid proposal
(define-constant PROPOSAL-EXECUTION-DELAY u144) ;; ~1 day in blocks

;; Data Variables
(define-data-var total-supply uint INITIAL-SUPPLY)
(define-data-var proposal-counter uint u0)
(define-data-var world-counter uint u0)
(define-data-var treasury-balance uint u0)

;; Data Maps

;; Token balances and allowances
(define-map token-balances principal uint)
(define-map token-allowances { owner: principal, spender: principal } uint)

;; DAO Members
(define-map dao-members principal {
    joined-at: uint,
    voting-power: uint,
    proposals-created: uint,
    votes-cast: uint
})

;; VR Worlds Registry
(define-map vr-worlds uint {
    name: (string-utf8 100),
    description: (string-utf8 500),
    creator: principal,
    created-at: uint,
    active: bool,
    access-type: (string-ascii 20), ;; "public", "private", "token-gated"
    world-url: (string-utf8 200),
    metadata-hash: (string-ascii 64),
    participant-count: uint,
    governance-weight: uint
})

;; Governance Proposals
(define-map proposals uint {
    id: uint,
    proposer: principal,
    title: (string-utf8 200),
    description: (string-utf8 1000),
    proposal-type: (string-ascii 50), ;; "world-update", "parameter-change", "treasury", "membership"
    target-world-id: (optional uint),
    proposed-changes: (string-utf8 1000),
    created-at: uint,
    voting-starts: uint,
    voting-ends: uint,
    executed: bool,
    execution-block: (optional uint),
    votes-for: uint,
    votes-against: uint,
    total-voting-power: uint
})

;; Individual votes on proposals
(define-map proposal-votes { proposal-id: uint, voter: principal } {
    vote: bool, ;; true = for, false = against
    voting-power: uint,
    timestamp: uint
})

;; World access permissions
(define-map world-permissions { world-id: uint, user: principal } {
    access-level: (string-ascii 20), ;; "owner", "admin", "member", "visitor"
    granted-at: uint,
    granted-by: principal
})

;; Initialize contract
(begin
  (map-set token-balances CONTRACT-OWNER INITIAL-SUPPLY)
  (map-set dao-members CONTRACT-OWNER {
    joined-at: stacks-block-height,
    voting-power: INITIAL-SUPPLY,
    proposals-created: u0,
    votes-cast: u0
  })
)

;; Private helper functions

(define-private (get-token-balance (account principal))
  (default-to u0 (map-get? token-balances account))
)

(define-private (set-token-balance (account principal) (balance uint))
  (if (> balance u0)
    (map-set token-balances account balance)
    (map-delete token-balances account)
  )
)

(define-private (update-voting-power (member principal))
  (let ((current-balance (get-token-balance member))
        (member-data (default-to { 
          joined-at: stacks-block-height, 
          voting-power: u0, 
          proposals-created: u0, 
          votes-cast: u0 
        } (map-get? dao-members member))))
    (map-set dao-members member (merge member-data { voting-power: current-balance }))
    (ok true)
  )
)

(define-private (is-proposal-active (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal (and 
      (>= stacks-block-height (get voting-starts proposal))
      (<= stacks-block-height (get voting-ends proposal))
      (not (get executed proposal))
    )
    false
  )
)

(define-private (calculate-proposal-result (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal (let (
      (votes-for (get votes-for proposal))
      (votes-against (get votes-against proposal))
      (total-votes (+ votes-for votes-against))
    )
      (and 
        (>= total-votes QUORUM-THRESHOLD)
        (> votes-for votes-against)
      )
    )
    false
  )
)

;; Public Functions - Token Management

(define-public (transfer (amount uint) (sender principal) (recipient principal) (memo (optional (buff 34))))
  (begin
    (asserts! (is-eq tx-sender sender) ERR-NOT-AUTHORIZED)
    (asserts! (>= (get-token-balance sender) amount) ERR-INSUFFICIENT-TOKENS)
    
    (set-token-balance sender (- (get-token-balance sender) amount))
    (set-token-balance recipient (+ (get-token-balance recipient) amount))
    
    (unwrap-panic (update-voting-power sender))
    (unwrap-panic (update-voting-power recipient))
    
    (print { 
      operation: "token-transfer", 
      sender: sender, 
      recipient: recipient, 
      amount: amount, 
      memo: memo 
    })
    (ok true)
  )
)

(define-public (mint-governance-tokens (recipient principal) (amount uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    (asserts! (> amount u0) ERR-INVALID-PARAMETERS)
    
    (set-token-balance recipient (+ (get-token-balance recipient) amount))
    (var-set total-supply (+ (var-get total-supply) amount))
    
    (unwrap-panic (update-voting-power recipient))
    
    (print { 
      operation: "mint-tokens", 
      recipient: recipient, 
      amount: amount 
    })
    (ok true)
  )
)

(define-public (burn-governance-tokens (amount uint))
  (begin
    (asserts! (>= (get-token-balance tx-sender) amount) ERR-INSUFFICIENT-TOKENS)
    
    (set-token-balance tx-sender (- (get-token-balance tx-sender) amount))
    (var-set total-supply (- (var-get total-supply) amount))
    
    (unwrap-panic (update-voting-power tx-sender))
    
    (print { 
      operation: "burn-tokens", 
      burner: tx-sender, 
      amount: amount 
    })
    (ok true)
  )
)

;; Public Functions - DAO Membership

(define-public (join-dao)
  (begin
    (asserts! (is-none (map-get? dao-members tx-sender)) ERR-NOT-AUTHORIZED)
    
    (map-set dao-members tx-sender {
      joined-at: stacks-block-height,
      voting-power: (get-token-balance tx-sender),
      proposals-created: u0,
      votes-cast: u0
    })
    
    (print { operation: "join-dao", member: tx-sender })
    (ok true)
  )
)

;; Public Functions - VR World Management

(define-public (register-vr-world 
  (name (string-utf8 100))
  (description (string-utf8 500))
  (access-type (string-ascii 20))
  (world-url (string-utf8 200))
  (metadata-hash (string-ascii 64))
)
  (let ((world-id (+ (var-get world-counter) u1)))
    (asserts! (>= (get-token-balance tx-sender) u1000) ERR-INSUFFICIENT-VOTING-POWER)
    (asserts! (or (is-eq access-type "public") (or (is-eq access-type "private") (is-eq access-type "token-gated"))) ERR-INVALID-PARAMETERS)
    
    (map-set vr-worlds world-id {
      name: name,
      description: description,
      creator: tx-sender,
      created-at: stacks-block-height,
      active: true,
      access-type: access-type,
      world-url: world-url,
      metadata-hash: metadata-hash,
      participant-count: u0,
      governance-weight: u1000
    })
    
    (map-set world-permissions { world-id: world-id, user: tx-sender } {
      access-level: "owner",
      granted-at: stacks-block-height,
      granted-by: tx-sender
    })
    
    (var-set world-counter world-id)
    
    (print { 
      operation: "register-world", 
      world-id: world-id, 
      creator: tx-sender, 
      name: name 
    })
    (ok world-id)
  )
)

(define-public (update-world-metadata
  (world-id uint)
  (description (string-utf8 500))
  (world-url (string-utf8 200))
  (metadata-hash (string-ascii 64))
)
  (match (map-get? vr-worlds world-id)
    world (begin
      (asserts! (is-eq (get creator world) tx-sender) ERR-NOT-AUTHORIZED)
      
      (map-set vr-worlds world-id (merge world {
        description: description,
        world-url: world-url,
        metadata-hash: metadata-hash
      }))
      
      (print { 
        operation: "update-world", 
        world-id: world-id, 
        updater: tx-sender 
      })
      (ok true)
    )
    ERR-WORLD-NOT-FOUND
  )
)

;; Public Functions - Governance Proposals

(define-public (create-proposal
  (title (string-utf8 200))
  (description (string-utf8 1000))
  (proposal-type (string-ascii 50))
  (target-world-id (optional uint))
  (proposed-changes (string-utf8 1000))
)
  (let ((proposal-id (+ (var-get proposal-counter) u1))
        (voting-power (get-token-balance tx-sender)))
    
    (asserts! (>= voting-power MINIMUM-PROPOSAL-THRESHOLD) ERR-INSUFFICIENT-VOTING-POWER)
    (asserts! (is-some (map-get? dao-members tx-sender)) ERR-NOT-AUTHORIZED)
    
    (map-set proposals proposal-id {
      id: proposal-id,
      proposer: tx-sender,
      title: title,
      description: description,
      proposal-type: proposal-type,
      target-world-id: target-world-id,
      proposed-changes: proposed-changes,
      created-at: stacks-block-height,
      voting-starts: (+ stacks-block-height u10), ;; Short delay before voting starts
      voting-ends: (+ stacks-block-height VOTING-PERIOD),
      executed: false,
      execution-block: none,
      votes-for: u0,
      votes-against: u0,
      total-voting-power: u0
    })
    
    ;; Update member statistics
    (match (map-get? dao-members tx-sender)
      member (map-set dao-members tx-sender 
        (merge member { proposals-created: (+ (get proposals-created member) u1) })
      )
      false
    )
    
    (var-set proposal-counter proposal-id)
    
    (print { 
      operation: "create-proposal", 
      proposal-id: proposal-id, 
      proposer: tx-sender, 
      title: title 
    })
    (ok proposal-id)
  )
)

(define-public (cast-vote (proposal-id uint) (vote bool))
  (let ((voting-power (get-token-balance tx-sender))
        (vote-key { proposal-id: proposal-id, voter: tx-sender }))
    
    (asserts! (is-proposal-active proposal-id) ERR-VOTING-CLOSED)
    (asserts! (> voting-power u0) ERR-INSUFFICIENT-VOTING-POWER)
    (asserts! (is-none (map-get? proposal-votes vote-key)) ERR-ALREADY-VOTED)
    
    ;; Record the vote
    (map-set proposal-votes vote-key {
      vote: vote,
      voting-power: voting-power,
      timestamp: stacks-block-height
    })
    
    ;; Update proposal vote counts
    (match (map-get? proposals proposal-id)
      proposal (map-set proposals proposal-id (merge proposal {
        votes-for: (if vote (+ (get votes-for proposal) voting-power) (get votes-for proposal)),
        votes-against: (if vote (get votes-against proposal) (+ (get votes-against proposal) voting-power)),
        total-voting-power: (+ (get total-voting-power proposal) voting-power)
      }))
      false
    )
    
    ;; Update member statistics
    (match (map-get? dao-members tx-sender)
      member (map-set dao-members tx-sender 
        (merge member { votes-cast: (+ (get votes-cast member) u1) })
      )
      false
    )
    
    (print { 
      operation: "cast-vote", 
      proposal-id: proposal-id, 
      voter: tx-sender, 
      vote: vote, 
      voting-power: voting-power 
    })
    (ok true)
  )
)

(define-public (execute-proposal (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal (begin
      (asserts! (not (get executed proposal)) ERR-PROPOSAL-ALREADY-EXECUTED)
      (asserts! (> stacks-block-height (get voting-ends proposal)) ERR-VOTING-CLOSED)
      (asserts! (calculate-proposal-result proposal-id) ERR-PROPOSAL-NOT-PASSED)
      
      ;; Mark proposal as executed
      (map-set proposals proposal-id (merge proposal {
        executed: true,
        execution-block: (some stacks-block-height)
      }))
      
      (print { 
        operation: "execute-proposal", 
        proposal-id: proposal-id, 
        executor: tx-sender 
      })
      (ok true)
    )
    ERR-PROPOSAL-NOT-FOUND
  )
)

;; Read-only functions

(define-read-only (get-balance (account principal))
  (get-token-balance account)
)

(define-read-only (get-total-supply)
  (var-get total-supply)
)

(define-read-only (get-dao-member (member principal))
  (map-get? dao-members member)
)

(define-read-only (get-vr-world (world-id uint))
  (map-get? vr-worlds world-id)
)

(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals proposal-id)
)

(define-read-only (get-vote (proposal-id uint) (voter principal))
  (map-get? proposal-votes { proposal-id: proposal-id, voter: voter })
)

(define-read-only (get-world-permission (world-id uint) (user principal))
  (map-get? world-permissions { world-id: world-id, user: user })
)

(define-read-only (get-proposal-status (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal (let (
      (is-active (is-proposal-active proposal-id))
      (has-passed (calculate-proposal-result proposal-id))
      (votes-for (get votes-for proposal))
      (votes-against (get votes-against proposal))
      (total-votes (+ votes-for votes-against))
    )
      (some {
        active: is-active,
        passed: has-passed,
        executed: (get executed proposal),
        votes-for: votes-for,
        votes-against: votes-against,
        total-votes: total-votes,
        participation-rate: (if (> (var-get total-supply) u0) 
          (/ (* total-votes u100) (var-get total-supply)) 
          u0
        )
      })
    )
    none
  )
)

(define-read-only (get-contract-info)
  {
    name: TOKEN-NAME,
    symbol: TOKEN-SYMBOL,
    decimals: TOKEN-DECIMALS,
    total-supply: (var-get total-supply),
    total-proposals: (var-get proposal-counter),
    total-worlds: (var-get world-counter),
    treasury-balance: (var-get treasury-balance),
    voting-period: VOTING-PERIOD,
    proposal-threshold: MINIMUM-PROPOSAL-THRESHOLD,
    quorum-threshold: QUORUM-THRESHOLD
  }
)

