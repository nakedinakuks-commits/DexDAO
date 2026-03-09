;; DexDAO - Transparent Exchange DAO Smart Contract
;; A decentralized governance system for managing exchange operations

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_INSUFFICIENT_BALANCE (err u101))
(define-constant ERR_PROPOSAL_NOT_FOUND (err u102))
(define-constant ERR_VOTING_PERIOD_ENDED (err u103))
(define-constant ERR_VOTING_PERIOD_ACTIVE (err u104))
(define-constant ERR_ALREADY_VOTED (err u105))
(define-constant ERR_INSUFFICIENT_TOKENS (err u106))
(define-constant ERR_PROPOSAL_EXECUTED (err u107))
(define-constant ERR_QUORUM_NOT_REACHED (err u108))
(define-constant ERR_PROPOSAL_NOT_PASSED (err u109))
(define-constant ERR_INVALID_AMOUNT (err u110))

;; Token configuration
(define-constant TOKEN_NAME "DexDAO Governance Token")
(define-constant TOKEN_SYMBOL "DEXDAO")
(define-constant TOKEN_DECIMALS u6)
(define-constant TOTAL_SUPPLY u1000000000000) ;; 1M tokens with 6 decimals

;; Governance parameters
(define-constant MIN_PROPOSAL_TOKENS u1000000) ;; 1 token with decimals
(define-constant VOTING_PERIOD u1440) ;; blocks (~10 days)
(define-constant EXECUTION_DELAY u144) ;; blocks (~1 day)
(define-constant QUORUM_PERCENTAGE u20) ;; 20% of total supply

;; Data Variables
(define-data-var proposal-counter uint u0)
(define-data-var treasury-balance uint u0)
(define-data-var contract-paused bool false)

;; Token balance mapping
(define-map token-balances principal uint)

;; Proposal structure
(define-map proposals
  { proposal-id: uint }
  {
    proposer: principal,
    title: (string-ascii 50),
    description: (string-ascii 500),
    voting-start: uint,
    voting-end: uint,
    yes-votes: uint,
    no-votes: uint,
    abstain-votes: uint,
    executed: bool,
    proposal-type: (string-ascii 20),
    target-address: (optional principal),
    target-amount: uint
  }
)

;; Vote tracking
(define-map votes
  { proposal-id: uint, voter: principal }
  { 
    vote-type: (string-ascii 10), ;; "yes", "no", "abstain"
    vote-weight: uint,
    block-height: uint
  }
)

;; Delegate mapping for voting power
(define-map vote-delegates
  { delegator: principal }
  { delegate: principal, delegated-at: uint }
)

;; Token allowances for transfers
(define-map token-allowances
  { owner: principal, spender: principal }
  { allowance: uint }
)

;; Initialize contract with token distribution
(define-private (initialize-contract)
  (begin
    (map-set token-balances CONTRACT_OWNER TOTAL_SUPPLY)
    (ok true)
  )
)

;; Token functions
(define-public (transfer (amount uint) (sender principal) (recipient principal) (memo (optional (buff 34))))
  (begin
    (asserts! (or (is-eq tx-sender sender) (is-eq tx-sender CONTRACT_OWNER)) ERR_UNAUTHORIZED)
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (let ((sender-balance (default-to u0 (map-get? token-balances sender))))
      (asserts! (>= sender-balance amount) ERR_INSUFFICIENT_BALANCE)
      (map-set token-balances sender (- sender-balance amount))
      (map-set token-balances recipient (+ (default-to u0 (map-get? token-balances recipient)) amount))
      (ok true)
    )
  )
)

(define-read-only (get-balance (account principal))
  (default-to u0 (map-get? token-balances account))
)

(define-read-only (get-total-supply)
  TOTAL_SUPPLY
)

(define-read-only (get-token-info)
  {
    name: TOKEN_NAME,
    symbol: TOKEN_SYMBOL,
    decimals: TOKEN_DECIMALS,
    total-supply: TOTAL_SUPPLY
  }
)

;; Mint tokens for exchange participation rewards
(define-public (mint-tokens (recipient principal) (amount uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (map-set token-balances recipient (+ (get-balance recipient) amount))
    (ok true)
  )
)

;; Governance functions
(define-public (create-proposal 
    (title (string-ascii 50)) 
    (description (string-ascii 500)) 
    (proposal-type (string-ascii 20))
    (target-address (optional principal))
    (target-amount uint))
  (let (
    (proposer-balance (get-balance tx-sender))
    (proposal-id (+ (var-get proposal-counter) u1))
    (current-block stacks-block-height)
  )
    (asserts! (>= proposer-balance MIN_PROPOSAL_TOKENS) ERR_INSUFFICIENT_TOKENS)
    (asserts! (not (var-get contract-paused)) ERR_UNAUTHORIZED)
    
    (map-set proposals
      { proposal-id: proposal-id }
      {
        proposer: tx-sender,
        title: title,
        description: description,
        voting-start: current-block,
        voting-end: (+ current-block VOTING_PERIOD),
        yes-votes: u0,
        no-votes: u0,
        abstain-votes: u0,
        executed: false,
        proposal-type: proposal-type,
        target-address: target-address,
        target-amount: target-amount
      }
    )
    (var-set proposal-counter proposal-id)
    (ok proposal-id)
  )
)

(define-public (vote (proposal-id uint) (vote-type (string-ascii 10)))
  (let (
    (proposal (unwrap! (map-get? proposals { proposal-id: proposal-id }) ERR_PROPOSAL_NOT_FOUND))
    (voter-balance (get-voting-power tx-sender))
    (current-block stacks-block-height)
  )
    (asserts! (<= current-block (get voting-end proposal)) ERR_VOTING_PERIOD_ENDED)
    (asserts! (>= current-block (get voting-start proposal)) ERR_VOTING_PERIOD_ACTIVE)
    (asserts! (is-none (map-get? votes { proposal-id: proposal-id, voter: tx-sender })) ERR_ALREADY_VOTED)
    (asserts! (> voter-balance u0) ERR_INSUFFICIENT_TOKENS)
    (asserts! (not (var-get contract-paused)) ERR_UNAUTHORIZED)
    
    ;; Record the vote
    (map-set votes 
      { proposal-id: proposal-id, voter: tx-sender }
      { vote-type: vote-type, vote-weight: voter-balance, block-height: current-block }
    )
    
    ;; Update proposal vote counts
    (if (is-eq vote-type "yes")
      (map-set proposals { proposal-id: proposal-id }
        (merge proposal { yes-votes: (+ (get yes-votes proposal) voter-balance) }))
      (if (is-eq vote-type "no")
        (map-set proposals { proposal-id: proposal-id }
          (merge proposal { no-votes: (+ (get no-votes proposal) voter-balance) }))
        (map-set proposals { proposal-id: proposal-id }
          (merge proposal { abstain-votes: (+ (get abstain-votes proposal) voter-balance) }))
      )
    )
    (ok true)
  )
)

(define-public (execute-proposal (proposal-id uint))
  (let (
    (proposal (unwrap! (map-get? proposals { proposal-id: proposal-id }) ERR_PROPOSAL_NOT_FOUND))
    (current-block stacks-block-height)
    (total-votes (+ (+ (get yes-votes proposal) (get no-votes proposal)) (get abstain-votes proposal)))
    (quorum-required (/ (* TOTAL_SUPPLY QUORUM_PERCENTAGE) u100))
  )
    (asserts! (> current-block (+ (get voting-end proposal) EXECUTION_DELAY)) ERR_VOTING_PERIOD_ACTIVE)
    (asserts! (not (get executed proposal)) ERR_PROPOSAL_EXECUTED)
    (asserts! (>= total-votes quorum-required) ERR_QUORUM_NOT_REACHED)
    (asserts! (> (get yes-votes proposal) (get no-votes proposal)) ERR_PROPOSAL_NOT_PASSED)
    (asserts! (not (var-get contract-paused)) ERR_UNAUTHORIZED)
    
    ;; Mark proposal as executed
    (map-set proposals { proposal-id: proposal-id }
      (merge proposal { executed: true })
    )
    
    ;; Execute proposal based on type
    (if (is-eq (get proposal-type proposal) "treasury-spend")
      (execute-treasury-spend (get target-address proposal) (get target-amount proposal))
      (if (is-eq (get proposal-type proposal) "param-change")
        (ok true) ;; Parameter changes would be handled here
        (ok true) ;; Other proposal types
      )
    )
  )
)

;; Treasury management
(define-public (deposit-treasury (amount uint))
  (begin
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (try! (transfer amount tx-sender (as-contract tx-sender) none))
    (var-set treasury-balance (+ (var-get treasury-balance) amount))
    (ok true)
  )
)

(define-private (execute-treasury-spend (target (optional principal)) (amount uint))
  (match target
    recipient 
    (begin
      (asserts! (>= (var-get treasury-balance) amount) ERR_INSUFFICIENT_BALANCE)
      (try! (as-contract (transfer amount tx-sender recipient none)))
      (var-set treasury-balance (- (var-get treasury-balance) amount))
      (ok true)
    )
    ERR_UNAUTHORIZED
  )
)

;; Vote delegation functions
(define-public (delegate-vote (delegate principal))
  (begin
    (asserts! (not (is-eq tx-sender delegate)) ERR_UNAUTHORIZED)
    (map-set vote-delegates 
      { delegator: tx-sender }
      { delegate: delegate, delegated-at: stacks-block-height }
    )
    (ok true)
  )
)

(define-public (revoke-delegation)
  (begin
    (map-delete vote-delegates { delegator: tx-sender })
    (ok true)
  )
)

(define-read-only (get-voting-power (voter principal))
  (let ((delegate-info (map-get? vote-delegates { delegator: voter })))
    (match delegate-info
      delegation (get-balance (get delegate delegation))
      (get-balance voter)
    )
  )
)

;; Administrative functions
(define-public (pause-contract)
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (var-set contract-paused true)
    (ok true)
  )
)

(define-public (unpause-contract)
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (var-set contract-paused false)
    (ok true)
  )
)

;; Read-only functions
(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals { proposal-id: proposal-id })
)

(define-read-only (get-vote (proposal-id uint) (voter principal))
  (map-get? votes { proposal-id: proposal-id, voter: voter })
)

(define-read-only (get-proposal-count)
  (var-get proposal-counter)
)

(define-read-only (get-treasury-balance)
  (var-get treasury-balance)
)

(define-read-only (is-contract-paused)
  (var-get contract-paused)
)

(define-read-only (get-governance-parameters)
  {
    min-proposal-tokens: MIN_PROPOSAL_TOKENS,
    voting-period: VOTING_PERIOD,
    execution-delay: EXECUTION_DELAY,
    quorum-percentage: QUORUM_PERCENTAGE
  }
)

(define-read-only (get-proposal-status (proposal-id uint))
  (let (
    (proposal (unwrap! (map-get? proposals { proposal-id: proposal-id }) ERR_PROPOSAL_NOT_FOUND))
    (current-block stacks-block-height)
    (total-votes (+ (+ (get yes-votes proposal) (get no-votes proposal)) (get abstain-votes proposal)))
    (quorum-required (/ (* TOTAL_SUPPLY QUORUM_PERCENTAGE) u100))
  )
    (ok {
      status: (if (get executed proposal)
                "executed"
                (if (> current-block (get voting-end proposal))
                  (if (and (>= total-votes quorum-required) 
                           (> (get yes-votes proposal) (get no-votes proposal)))
                    "passed"
                    "failed")
                  "active")),
      quorum-reached: (>= total-votes quorum-required),
      votes-cast: total-votes,
      yes-percentage: (if (> total-votes u0) (/ (* (get yes-votes proposal) u100) total-votes) u0),
      no-percentage: (if (> total-votes u0) (/ (* (get no-votes proposal) u100) total-votes) u0)
    })
  )
)

;; Initialize the contract
(initialize-contract)

