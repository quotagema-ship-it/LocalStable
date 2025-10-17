;; LocalStable Community Stablecoin Token Contract
;; Implements SIP-010 fungible token standard with stability mechanisms
;; and community governance controls

;; SIP-010 compatible fungible token implementation

;; Token constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant TOKEN_NAME "LocalStable")
(define-constant TOKEN_SYMBOL "LOCAL")
(define-constant TOKEN_DECIMALS u6)

;; Error constants
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_INSUFFICIENT_BALANCE (err u101))
(define-constant ERR_INVALID_AMOUNT (err u102))
(define-constant ERR_INVALID_RECIPIENT (err u103))
(define-constant ERR_MINTING_DISABLED (err u104))
(define-constant ERR_BURNING_DISABLED (err u105))
(define-constant ERR_INSUFFICIENT_COLLATERAL (err u106))
(define-constant ERR_MINT_LIMIT_EXCEEDED (err u107))

;; Data variables
(define-data-var token-uri (string-utf8 256) u"https://localstable.dao/metadata.json")
(define-data-var minting-enabled bool true)
(define-data-var burning-enabled bool true)
(define-data-var mint-limit uint u100000000000000) ;; 100M tokens with 6 decimals
(define-data-var collateral-ratio uint u150) ;; 150% collateralization requirement
(define-data-var total-collateral uint u0)

;; Maps
(define-map token-balances principal uint)
(define-map token-supplies uint uint)
(define-map authorized-minters principal bool)
(define-map user-collateral principal uint)

;; Initialize total supply
(map-set token-supplies u0 u0)

;; SIP-010 Standard Functions

(define-public (transfer (amount uint) (from principal) (to principal) (memo (optional (buff 34))))
  (begin
    (asserts! (or (is-eq from tx-sender) (is-eq from contract-caller)) ERR_UNAUTHORIZED)
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (asserts! (not (is-eq from to)) ERR_INVALID_RECIPIENT)
    (let ((from-balance (get-balance from))
          (to-balance (get-balance to)))
      (asserts! (>= from-balance amount) ERR_INSUFFICIENT_BALANCE)
      (try! (ft-transfer? local-token amount from to))
      (map-set token-balances from (- from-balance amount))
      (map-set token-balances to (+ to-balance amount))
      (match memo to-print (print to-print) 0x)
      (ok true))))

(define-read-only (get-name)
  (ok TOKEN_NAME))

(define-read-only (get-symbol)
  (ok TOKEN_SYMBOL))

(define-read-only (get-decimals)
  (ok TOKEN_DECIMALS))

(define-read-only (get-balance (who principal))
  (default-to u0 (map-get? token-balances who)))

(define-read-only (get-total-supply)
  (default-to u0 (map-get? token-supplies u0)))

(define-read-only (get-token-uri)
  (ok (some (var-get token-uri))))

;; Define the fungible token
(define-fungible-token local-token)

;; Administrative Functions

(define-public (set-token-uri (new-uri (string-utf8 256)))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (var-set token-uri new-uri)
    (ok true)))

(define-public (set-minting-enabled (enabled bool))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (var-set minting-enabled enabled)
    (ok true)))

(define-public (set-burning-enabled (enabled bool))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (var-set burning-enabled enabled)
    (ok true)))

(define-public (set-mint-limit (new-limit uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (var-set mint-limit new-limit)
    (ok true)))

(define-public (set-collateral-ratio (new-ratio uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (>= new-ratio u100) ERR_INVALID_AMOUNT) ;; At least 100%
    (var-set collateral-ratio new-ratio)
    (ok true)))

(define-public (authorize-minter (minter principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (map-set authorized-minters minter true)
    (ok true)))

(define-public (revoke-minter (minter principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (map-delete authorized-minters minter)
    (ok true)))

;; Minting and Burning Functions

(define-public (mint-tokens (amount uint) (recipient principal))
  (let ((current-supply (get-total-supply))
        (new-supply (+ current-supply amount))
        (recipient-balance (get-balance recipient))
        (required-collateral (/ (* amount (var-get collateral-ratio)) u100)))
    (asserts! (var-get minting-enabled) ERR_MINTING_DISABLED)
    (asserts! (or (is-eq tx-sender CONTRACT_OWNER) 
                  (default-to false (map-get? authorized-minters tx-sender))) ERR_UNAUTHORIZED)
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (asserts! (<= new-supply (var-get mint-limit)) ERR_MINT_LIMIT_EXCEEDED)
    (asserts! (>= (var-get total-collateral) required-collateral) ERR_INSUFFICIENT_COLLATERAL)
    (try! (ft-mint? local-token amount recipient))
    (map-set token-balances recipient (+ recipient-balance amount))
    (map-set token-supplies u0 new-supply)
    (print {action: "mint", amount: amount, recipient: recipient})
    (ok true)))

(define-public (burn-tokens (amount uint))
  (let ((sender-balance (get-balance tx-sender))
        (current-supply (get-total-supply))
        (new-supply (- current-supply amount)))
    (asserts! (var-get burning-enabled) ERR_BURNING_DISABLED)
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (asserts! (>= sender-balance amount) ERR_INSUFFICIENT_BALANCE)
    (try! (ft-burn? local-token amount tx-sender))
    (map-set token-balances tx-sender (- sender-balance amount))
    (map-set token-supplies u0 new-supply)
    (print {action: "burn", amount: amount, burner: tx-sender})
    (ok true)))

;; Collateral Management Functions

(define-public (deposit-collateral (amount uint))
  (let ((user-current-collateral (default-to u0 (map-get? user-collateral tx-sender))))
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    ;; Transfer STX as collateral (simplified for this example)
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (map-set user-collateral tx-sender (+ user-current-collateral amount))
    (var-set total-collateral (+ (var-get total-collateral) amount))
    (print {action: "deposit-collateral", amount: amount, user: tx-sender})
    (ok true)))

(define-public (withdraw-collateral (amount uint))
  (let ((user-current-collateral (default-to u0 (map-get? user-collateral tx-sender))))
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (asserts! (>= user-current-collateral amount) ERR_INSUFFICIENT_BALANCE)
    ;; Check if withdrawal maintains system collateralization
    (let ((new-total-collateral (- (var-get total-collateral) amount))
          (current-supply (get-total-supply))
          (required-collateral (/ (* current-supply (var-get collateral-ratio)) u100)))
      (asserts! (>= new-total-collateral required-collateral) ERR_INSUFFICIENT_COLLATERAL)
      ;; Transfer STX back to user
      (try! (as-contract (stx-transfer? amount tx-sender tx-sender)))
      (map-set user-collateral tx-sender (- user-current-collateral amount))
      (var-set total-collateral new-total-collateral)
      (print {action: "withdraw-collateral", amount: amount, user: tx-sender})
      (ok true))))

;; Read-only functions for system state

(define-read-only (get-minting-enabled)
  (var-get minting-enabled))

(define-read-only (get-burning-enabled)
  (var-get burning-enabled))

(define-read-only (get-mint-limit)
  (var-get mint-limit))

(define-read-only (get-collateral-ratio)
  (var-get collateral-ratio))

(define-read-only (get-total-collateral)
  (var-get total-collateral))

(define-read-only (get-user-collateral (user principal))
  (default-to u0 (map-get? user-collateral user)))

(define-read-only (is-authorized-minter (minter principal))
  (default-to false (map-get? authorized-minters minter)))

(define-read-only (get-system-health)
  (let ((current-supply (get-total-supply))
        (system-collateral (var-get total-collateral))
        (required-collateral (/ (* current-supply (var-get collateral-ratio)) u100)))
    {
      total-supply: current-supply,
      total-collateral: system-collateral,
      required-collateral: required-collateral,
      collateralization-ratio: (if (> current-supply u0) 
                                  (/ (* system-collateral u100) current-supply) 
                                  u0),
      is-healthy: (>= system-collateral required-collateral)
    }))

;; Emergency functions

(define-public (emergency-pause)
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (var-set minting-enabled false)
    (var-set burning-enabled false)
    (print {action: "emergency-pause"})
    (ok true)))

(define-public (emergency-unpause)
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (var-set minting-enabled true)
    (var-set burning-enabled true)
    (print {action: "emergency-unpause"})
    (ok true)))

;; title: stablecoin-token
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

