;; credential-controller
;; Controller handling business logic for credential, upgrades and permissions

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-invalid-credential (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-not-found (err u104))
(define-constant err-invalid-oracle (err u105))
(define-constant err-expired (err u106))
(define-constant err-insufficient-score (err u107))
(define-constant err-upgrade-disabled (err u108))

;; Data Variables
(define-data-var contract-admin principal contract-owner)
(define-data-var credential-counter uint u0)
(define-data-var achievement-counter uint u0)
(define-data-var upgrade-enabled bool true)
(define-data-var minimum-reputation-score uint u50)

;; Data Maps
(define-map authorized-oracles principal bool)

(define-map gaming-credentials
  { credential-id: uint }
  {
    player: principal,
    game-id: (string-ascii 50),
    achievement-type: (string-ascii 50),
    score: uint,
    issued-at: uint,
    expires-at: uint,
    verified-by: principal,
    metadata-hash: (buff 32)
  }
)

(define-map player-achievements
  { player: principal, game-id: (string-ascii 50) }
  {
    total-credentials: uint,
    reputation-score: uint,
    last-updated: uint
  }
)

(define-map achievement-types
  (string-ascii 50)
  {
    min-score: uint,
    active: bool
  }
)

(define-map player-credential-list
  { player: principal, index: uint }
  uint
)

(define-map player-credential-count principal uint)

(define-map oracle-statistics
  principal
  {
    total-verified: uint,
    last-verification: uint
  }
)

(define-map game-registry
  (string-ascii 50)
  {
    active: bool,
    total-players: uint
  }
)

;; Authorization Functions
(define-private (is-contract-admin (caller principal))
  (is-eq caller (var-get contract-admin))
)

(define-private (is-authorized-oracle (caller principal))
  (default-to false (map-get? authorized-oracles caller))
)

;; Admin Functions
(define-public (set-contract-admin (new-admin principal))
  (begin
    (asserts! (is-contract-admin tx-sender) err-owner-only)
    (ok (var-set contract-admin new-admin))
  )
)

(define-public (add-authorized-oracle (oracle principal))
  (begin
    (asserts! (is-contract-admin tx-sender) err-owner-only)
    (map-set authorized-oracles oracle true)
    (ok true)
  )
)

(define-public (remove-authorized-oracle (oracle principal))
  (begin
    (asserts! (is-contract-admin tx-sender) err-owner-only)
    (map-delete authorized-oracles oracle)
    (ok true)
  )
)

(define-public (toggle-upgrade-capability (enabled bool))
  (begin
    (asserts! (is-contract-admin tx-sender) err-owner-only)
    (ok (var-set upgrade-enabled enabled))
  )
)

(define-public (set-minimum-reputation (score uint))
  (begin
    (asserts! (is-contract-admin tx-sender) err-owner-only)
    (ok (var-set minimum-reputation-score score))
  )
)

(define-public (register-achievement-type
  (achievement-type (string-ascii 50))
  (min-score uint)
)
  (begin
    (asserts! (is-contract-admin tx-sender) err-owner-only)
    (map-set achievement-types achievement-type {
      min-score: min-score,
      active: true
    })
    (ok true)
  )
)

(define-public (register-game (game-id (string-ascii 50)))
  (begin
    (asserts! (is-contract-admin tx-sender) err-owner-only)
    (map-set game-registry game-id {
      active: true,
      total-players: u0
    })
    (ok true)
  )
)

;; Core Credential Functions
(define-public (issue-gaming-credential
  (player principal)
  (game-id (string-ascii 50))
  (achievement-type (string-ascii 50))
  (score uint)
  (validity-blocks uint)
  (metadata-hash (buff 32))
)
  (let
    (
      (credential-id (+ (var-get credential-counter) u1))
      (current-block stacks-block-height)
      (expires-at (+ stacks-block-height validity-blocks))
      (oracle tx-sender)
    )
    (asserts! (is-authorized-oracle oracle) err-not-authorized)
    
    ;; Store credential
    (map-set gaming-credentials
      { credential-id: credential-id }
      {
        player: player,
        game-id: game-id,
        achievement-type: achievement-type,
        score: score,
        issued-at: current-block,
        expires-at: expires-at,
        verified-by: oracle,
        metadata-hash: metadata-hash
      }
    )
    
    ;; Update player achievements
    (let
      (
        (current-stats (default-to
          { total-credentials: u0, reputation-score: u0, last-updated: u0 }
          (map-get? player-achievements { player: player, game-id: game-id })
        ))
      )
      (map-set player-achievements
        { player: player, game-id: game-id }
        {
          total-credentials: (+ (get total-credentials current-stats) u1),
          reputation-score: (+ (get reputation-score current-stats) score),
          last-updated: current-block
        }
      )
    )
    
    ;; Update player credential list
    (let
      (
        (player-count (default-to u0 (map-get? player-credential-count player)))
      )
      (map-set player-credential-list
        { player: player, index: player-count }
        credential-id
      )
      (map-set player-credential-count player (+ player-count u1))
    )
    
    ;; Update oracle statistics
    (let
      (
        (oracle-stats (default-to
          { total-verified: u0, last-verification: u0 }
          (map-get? oracle-statistics oracle)
        ))
      )
      (map-set oracle-statistics oracle {
        total-verified: (+ (get total-verified oracle-stats) u1),
        last-verification: current-block
      })
    )
    
    ;; Update game registry
    (match (map-get? game-registry game-id)
      game-info
        (map-set game-registry game-id
          (merge game-info { total-players: (+ (get total-players game-info) u1) })
        )
      true
    )
    
    (var-set credential-counter credential-id)
    (ok credential-id)
  )
)

;; Read-only Functions
(define-read-only (get-credential (credential-id uint))
  (ok (map-get? gaming-credentials { credential-id: credential-id }))
)

(define-read-only (verify-credential (credential-id uint))
  (match (map-get? gaming-credentials { credential-id: credential-id })
    credential
      (ok {
        valid: (< stacks-block-height (get expires-at credential)),
        expired: (>= stacks-block-height (get expires-at credential)),
        score: (get score credential)
      })
    err-not-found
  )
)

(define-read-only (get-player-achievements
  (player principal)
  (game-id (string-ascii 50))
)
  (ok (map-get? player-achievements { player: player, game-id: game-id }))
)

(define-read-only (get-player-credential-count (player principal))
  (ok (default-to u0 (map-get? player-credential-count player)))
)

(define-read-only (get-player-credential-at-index
  (player principal)
  (index uint)
)
  (ok (map-get? player-credential-list { player: player, index: index }))
)

(define-read-only (get-oracle-statistics (oracle principal))
  (ok (map-get? oracle-statistics oracle))
)

(define-read-only (is-oracle-authorized (oracle principal))
  (ok (is-authorized-oracle oracle))
)

(define-read-only (get-achievement-type (achievement-type (string-ascii 50)))
  (ok (map-get? achievement-types achievement-type))
)

(define-read-only (get-game-info (game-id (string-ascii 50)))
  (ok (map-get? game-registry game-id))
)

(define-read-only (get-contract-admin)
  (ok (var-get contract-admin))
)

(define-read-only (get-credential-counter)
  (ok (var-get credential-counter))
)

(define-read-only (is-upgrade-enabled)
  (ok (var-get upgrade-enabled))
)

(define-read-only (get-minimum-reputation-score)
  (ok (var-get minimum-reputation-score))
)

;; Initialize contract owner as authorized oracle
(map-set authorized-oracles contract-owner true)

;; title: credential-controller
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

