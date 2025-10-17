;; LocalStable DAO Governance Contract
;; Manages community proposals, voting, and treasury operations
;; for the LocalStable Community Stablecoin DAO

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant DAO_NAME "LocalStable DAO")

;; Error constants
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_PROPOSAL_NOT_FOUND (err u201))
(define-constant ERR_PROPOSAL_EXPIRED (err u202))
(define-constant ERR_PROPOSAL_NOT_ACTIVE (err u203))
(define-constant ERR_ALREADY_VOTED (err u204))
(define-constant ERR_INSUFFICIENT_VOTING_POWER (err u205))
(define-constant ERR_PROPOSAL_NOT_PASSED (err u206))
(define-constant ERR_PROPOSAL_ALREADY_EXECUTED (err u207))
(define-constant ERR_INVALID_PROPOSAL_DURATION (err u208))
(define-constant ERR_INVALID_AMOUNT (err u209))
(define-constant ERR_QUORUM_NOT_MET (err u210))
(define-constant ERR_EXECUTION_PERIOD_ENDED (err u211))

;; Governance parameters
(define-data-var proposal-count uint u0)
(define-data-var min-proposal-threshold uint u1000000000) ;; 1000 LOCAL tokens required
(define-data-var voting-period uint u144) ;; 144 blocks (~24 hours)
(define-data-var execution-delay uint u144) ;; 144 blocks execution delay
(define-data-var quorum-threshold uint u10) ;; 10% of total supply required
(define-data-var treasury-balance uint u0)

;; Proposal status enum
(define-constant PROPOSAL_ACTIVE u1)
(define-constant PROPOSAL_PASSED u2)
(define-constant PROPOSAL_FAILED u3)
(define-constant PROPOSAL_EXECUTED u4)
(define-constant PROPOSAL_EXPIRED u5)

;; Proposal types
(define-constant PROPOSAL_TREASURY u1)
(define-constant PROPOSAL_PARAMETER u2)
(define-constant PROPOSAL_EMERGENCY u3)

;; Data structures
(define-map proposals
  uint
  {
    title: (string-utf8 256),
    description: (string-utf8 1024),
    proposer: principal,
    proposal-type: uint,
    target: (optional principal),
    amount: uint,
    parameter: (string-utf8 64),
    new-value: uint,
    start-block: uint,
    end-block: uint,
    votes-for: uint,
    votes-against: uint,
    total-votes: uint,
    status: uint,
    executed-block: (optional uint)
  })

(define-map proposal-votes
  {proposal-id: uint, voter: principal}
  {vote: bool, voting-power: uint, block-height: uint})

(define-map member-voting-power
  principal
  {power: uint, last-update: uint})

(define-map treasury-deposits
  principal
  uint)

;; DAO treasury functions
(define-public (deposit-to-treasury (amount uint))
  (begin
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (let ((current-deposit (default-to u0 (map-get? treasury-deposits tx-sender))))
      (map-set treasury-deposits tx-sender (+ current-deposit amount))
      (var-set treasury-balance (+ (var-get treasury-balance) amount))
      (print {action: "treasury-deposit", depositor: tx-sender, amount: amount})
      (ok true))))

;; Proposal creation and management
(define-public (create-proposal 
  (title (string-utf8 256)) 
  (description (string-utf8 1024)) 
  (proposal-type uint)
  (target (optional principal))
  (amount uint)
  (parameter (string-utf8 64))
  (new-value uint)
  (duration uint))
  (let ((proposer-voting-power (get-voting-power tx-sender))
        (proposal-id (+ (var-get proposal-count) u1))
        (start-block stacks-block-height)
        (end-block (+ stacks-block-height duration)))
    (asserts! (>= proposer-voting-power (var-get min-proposal-threshold)) ERR_INSUFFICIENT_VOTING_POWER)
    (asserts! (and (>= duration u72) (<= duration u1008)) ERR_INVALID_PROPOSAL_DURATION) ;; 12 hours to 1 week
    (asserts! (or (is-eq proposal-type PROPOSAL_TREASURY) 
                  (is-eq proposal-type PROPOSAL_PARAMETER)
                  (is-eq proposal-type PROPOSAL_EMERGENCY)) ERR_INVALID_AMOUNT)
    (map-set proposals proposal-id
      {
        title: title,
        description: description,
        proposer: tx-sender,
        proposal-type: proposal-type,
        target: target,
        amount: amount,
        parameter: parameter,
        new-value: new-value,
        start-block: start-block,
        end-block: end-block,
        votes-for: u0,
        votes-against: u0,
        total-votes: u0,
        status: PROPOSAL_ACTIVE,
        executed-block: none
      })
    (var-set proposal-count proposal-id)
    (print {action: "proposal-created", proposal-id: proposal-id, proposer: tx-sender, type: proposal-type})
    (ok proposal-id)))

(define-public (vote-on-proposal (proposal-id uint) (vote bool))
  (let ((proposal-data (unwrap! (map-get? proposals proposal-id) ERR_PROPOSAL_NOT_FOUND))
        (voter-power (get-voting-power tx-sender))
        (vote-key {proposal-id: proposal-id, voter: tx-sender}))
    (asserts! (is-eq (get status proposal-data) PROPOSAL_ACTIVE) ERR_PROPOSAL_NOT_ACTIVE)
    (asserts! (<= stacks-block-height (get end-block proposal-data)) ERR_PROPOSAL_EXPIRED)
    (asserts! (is-none (map-get? proposal-votes vote-key)) ERR_ALREADY_VOTED)
    (asserts! (> voter-power u0) ERR_INSUFFICIENT_VOTING_POWER)
    ;; Record the vote
    (map-set proposal-votes vote-key
      {
        vote: vote,
        voting-power: voter-power,
        block-height: stacks-block-height
      })
    ;; Update proposal vote counts
    (let ((new-votes-for (if vote (+ (get votes-for proposal-data) voter-power) (get votes-for proposal-data)))
          (new-votes-against (if (not vote) (+ (get votes-against proposal-data) voter-power) (get votes-against proposal-data)))
          (new-total-votes (+ (get total-votes proposal-data) voter-power)))
      (map-set proposals proposal-id
        (merge proposal-data
          {
            votes-for: new-votes-for,
            votes-against: new-votes-against,
            total-votes: new-total-votes
          }))
      (print {action: "vote-cast", proposal-id: proposal-id, voter: tx-sender, vote: vote, power: voter-power})
      (ok true))))

(define-public (finalize-proposal (proposal-id uint))
  (let ((proposal-data (unwrap! (map-get? proposals proposal-id) ERR_PROPOSAL_NOT_FOUND)))
    (asserts! (is-eq (get status proposal-data) PROPOSAL_ACTIVE) ERR_PROPOSAL_NOT_ACTIVE)
    (asserts! (> stacks-block-height (get end-block proposal-data)) ERR_PROPOSAL_EXPIRED)
    (let ((total-supply (contract-call? .stablecoin-token get-total-supply))
          (required-quorum (/ (* total-supply (var-get quorum-threshold)) u100))
          (votes-for (get votes-for proposal-data))
          (votes-against (get votes-against proposal-data))
          (total-votes (get total-votes proposal-data)))
      ;; Check quorum and determine result
      (let ((passed (and (>= total-votes required-quorum) (> votes-for votes-against)))
            (new-status (if passed PROPOSAL_PASSED PROPOSAL_FAILED)))
        (map-set proposals proposal-id
          (merge proposal-data {status: new-status}))
        (print {action: "proposal-finalized", proposal-id: proposal-id, passed: passed, votes-for: votes-for, votes-against: votes-against})
        (ok passed)))))

(define-public (execute-proposal (proposal-id uint))
  (let ((proposal-data (unwrap! (map-get? proposals proposal-id) ERR_PROPOSAL_NOT_FOUND)))
    (asserts! (is-eq (get status proposal-data) PROPOSAL_PASSED) ERR_PROPOSAL_NOT_PASSED)
    (asserts! (is-none (get executed-block proposal-data)) ERR_PROPOSAL_ALREADY_EXECUTED)
    (asserts! (>= stacks-block-height (+ (get end-block proposal-data) (var-get execution-delay))) ERR_EXECUTION_PERIOD_ENDED)
    ;; Execute based on proposal type
    (let ((proposal-type (get proposal-type proposal-data)))
      (if (is-eq proposal-type PROPOSAL_TREASURY)
        (execute-treasury-proposal proposal-id proposal-data)
        (if (is-eq proposal-type PROPOSAL_PARAMETER)
          (execute-parameter-proposal proposal-id proposal-data)
          (execute-emergency-proposal proposal-id proposal-data))))))

;; Private execution functions
(define-private (execute-treasury-proposal (proposal-id uint) (proposal-data (tuple (title (string-utf8 256)) (description (string-utf8 1024)) (proposer principal) (proposal-type uint) (target (optional principal)) (amount uint) (parameter (string-utf8 64)) (new-value uint) (start-block uint) (end-block uint) (votes-for uint) (votes-against uint) (total-votes uint) (status uint) (executed-block (optional uint)))))
  (let ((target (unwrap! (get target proposal-data) ERR_UNAUTHORIZED))
        (amount (get amount proposal-data)))
    (asserts! (<= amount (var-get treasury-balance)) ERR_INVALID_AMOUNT)
    (try! (as-contract (stx-transfer? amount tx-sender target)))
    (var-set treasury-balance (- (var-get treasury-balance) amount))
    (map-set proposals proposal-id
      (merge proposal-data {
        status: PROPOSAL_EXECUTED,
        executed-block: (some stacks-block-height)
      }))
    (print {action: "treasury-proposal-executed", proposal-id: proposal-id, target: target, amount: amount})
    (ok true)))

(define-private (execute-parameter-proposal (proposal-id uint) (proposal-data (tuple (title (string-utf8 256)) (description (string-utf8 1024)) (proposer principal) (proposal-type uint) (target (optional principal)) (amount uint) (parameter (string-utf8 64)) (new-value uint) (start-block uint) (end-block uint) (votes-for uint) (votes-against uint) (total-votes uint) (status uint) (executed-block (optional uint)))))
  (let ((parameter (get parameter proposal-data))
        (new-value (get new-value proposal-data)))
    ;; Update governance parameters based on parameter name
    (if (is-eq parameter u"min-proposal-threshold")
      (var-set min-proposal-threshold new-value)
      (if (is-eq parameter u"voting-period")
        (var-set voting-period new-value)
        (if (is-eq parameter u"quorum-threshold")
          (var-set quorum-threshold new-value)
          (var-set execution-delay new-value))))
    (map-set proposals proposal-id
      (merge proposal-data {
        status: PROPOSAL_EXECUTED,
        executed-block: (some stacks-block-height)
      }))
    (print {action: "parameter-proposal-executed", proposal-id: proposal-id, parameter: parameter, new-value: new-value})
    (ok true)))

(define-private (execute-emergency-proposal (proposal-id uint) (proposal-data (tuple (title (string-utf8 256)) (description (string-utf8 1024)) (proposer principal) (proposal-type uint) (target (optional principal)) (amount uint) (parameter (string-utf8 64)) (new-value uint) (start-block uint) (end-block uint) (votes-for uint) (votes-against uint) (total-votes uint) (status uint) (executed-block (optional uint)))))
  (begin
    ;; Emergency proposals can pause/unpause the system
    (if (> (get new-value proposal-data) u0)
      (try! (contract-call? .stablecoin-token emergency-pause))
      (try! (contract-call? .stablecoin-token emergency-unpause)))
    (map-set proposals proposal-id
      (merge proposal-data {
        status: PROPOSAL_EXECUTED,
        executed-block: (some stacks-block-height)
      }))
    (print {action: "emergency-proposal-executed", proposal-id: proposal-id})
    (ok true)))

;; Voting power management
(define-public (update-voting-power)
  (let ((token-balance (contract-call? .stablecoin-token get-balance tx-sender)))
    (map-set member-voting-power tx-sender
      {
        power: token-balance,
        last-update: stacks-block-height
      })
    (print {action: "voting-power-updated", member: tx-sender, power: token-balance})
    (ok token-balance)))

;; Read-only functions
(define-read-only (get-proposal-info (proposal-id uint))
  (map-get? proposals proposal-id))

(define-read-only (get-proposal-vote (proposal-id uint) (voter principal))
  (map-get? proposal-votes {proposal-id: proposal-id, voter: voter}))

(define-read-only (get-voting-power (member principal))
  (let ((member-data (map-get? member-voting-power member)))
    (match member-data
      data (get power data)
      (contract-call? .stablecoin-token get-balance member))))

(define-read-only (get-proposal-count)
  (var-get proposal-count))

(define-read-only (get-treasury-balance)
  (var-get treasury-balance))

(define-read-only (get-governance-parameters)
  {
    min-proposal-threshold: (var-get min-proposal-threshold),
    voting-period: (var-get voting-period),
    execution-delay: (var-get execution-delay),
    quorum-threshold: (var-get quorum-threshold)
  })

(define-read-only (get-user-treasury-deposit (user principal))
  (default-to u0 (map-get? treasury-deposits user)))

(define-read-only (check-proposal-status (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal-data
      (let ((current-status (get status proposal-data))
            (end-block (get end-block proposal-data)))
        (ok (if (and (is-eq current-status PROPOSAL_ACTIVE) (> stacks-block-height end-block))
             ;; Proposal has expired but not finalized
             PROPOSAL_EXPIRED
             current-status)))
    ERR_PROPOSAL_NOT_FOUND))

(define-read-only (calculate-voting-results (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal-data
      (let ((total-supply (contract-call? .stablecoin-token get-total-supply))
            (required-quorum (/ (* total-supply (var-get quorum-threshold)) u100))
            (votes-for (get votes-for proposal-data))
            (votes-against (get votes-against proposal-data))
            (total-votes (get total-votes proposal-data)))
        (ok {
          votes-for: votes-for,
          votes-against: votes-against,
          total-votes: total-votes,
          required-quorum: required-quorum,
          quorum-met: (>= total-votes required-quorum),
          would-pass: (and (>= total-votes required-quorum) (> votes-for votes-against))
        }))
    ERR_PROPOSAL_NOT_FOUND))

;; Administrative functions
(define-public (set-governance-parameter (parameter (string-utf8 64)) (new-value uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (if (is-eq parameter u"min-proposal-threshold")
      (var-set min-proposal-threshold new-value)
      (if (is-eq parameter u"voting-period")
        (var-set voting-period new-value)
        (if (is-eq parameter u"quorum-threshold")
          (var-set quorum-threshold new-value)
          (var-set execution-delay new-value))))
    (print {action: "governance-parameter-updated", parameter: parameter, new-value: new-value})
    (ok true)))

;; title: dao-governance
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

