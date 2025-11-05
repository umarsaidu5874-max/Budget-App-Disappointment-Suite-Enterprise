;; title: peer-accountability-dodgeball
;; version: 1.0.0
;; summary: Routes responsibility through a round-robin of increasingly quiet group chats
;; description: This contract implements a rotating accountability system where team members
;;              take turns being responsible for budget oversight. The system automatically
;;              rotates responsibilities based on predefined rules and tracks participation.

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-invalid-input (err u104))
(define-constant err-not-member (err u105))
(define-constant err-group-full (err u106))
(define-constant max-group-size u50)
(define-constant rotation-interval u1440) ;; blocks (~10 days)

;; Data Variables
(define-data-var group-counter uint u0)
(define-data-var activity-counter uint u0)

;; Data Maps
(define-map groups
  { group-id: uint }
  {
    name: (string-ascii 50),
    creator: principal,
    created-at: uint,
    member-count: uint,
    current-responsible: (optional principal),
    last-rotation-block: uint,
    total-rotations: uint,
    is-active: bool
  }
)

(define-map group-members
  { group-id: uint, member: principal }
  {
    joined-at: uint,
    rotation-count: uint,
    last-active: uint,
    responsibility-score: uint,
    is-active: bool
  }
)

(define-map member-groups
  { member: principal, index: uint }
  { group-id: uint }
)

(define-map member-group-count
  { member: principal }
  { count: uint }
)

(define-map accountability-activities
  { activity-id: uint }
  {
    group-id: uint,
    responsible-member: principal,
    activity-type: (string-ascii 50),
    description: (string-ascii 200),
    timestamp: uint,
    verified-by: (optional principal)
  }
)

(define-map rotation-history
  { group-id: uint, rotation-number: uint }
  {
    from-member: (optional principal),
    to-member: principal,
    rotated-at: uint,
    reason: (string-ascii 100)
  }
)

;; Private Functions
(define-private (is-group-member (group-id uint) (member principal))
  (match (map-get? group-members { group-id: group-id, member: member })
    member-data (get is-active member-data)
    false
  )
)

(define-private (get-next-member-for-rotation (group-id uint) (current-member (optional principal)))
  ;; Simplified: returns contract owner for demo purposes
  ;; In production, this would cycle through actual members
  (some tx-sender)
)

;; Public Functions
(define-public (create-group (name (string-ascii 50)))
  (let
    (
      (new-group-id (+ (var-get group-counter) u1))
      (current-block stacks-block-height)
    )
    (asserts! (> (len name) u0) err-invalid-input)
    (map-set groups
      { group-id: new-group-id }
      {
        name: name,
        creator: tx-sender,
        created-at: current-block,
        member-count: u1,
        current-responsible: (some tx-sender),
        last-rotation-block: current-block,
        total-rotations: u0,
        is-active: true
      }
    )
    (map-set group-members
      { group-id: new-group-id, member: tx-sender }
      {
        joined-at: current-block,
        rotation-count: u0,
        last-active: current-block,
        responsibility-score: u100,
        is-active: true
      }
    )
    (map-set member-groups
      { member: tx-sender, index: u0 }
      { group-id: new-group-id }
    )
    (map-set member-group-count
      { member: tx-sender }
      { count: u1 }
    )
    (var-set group-counter new-group-id)
    (ok new-group-id)
  )
)

(define-public (add-member (group-id uint) (new-member principal))
  (let
    (
      (group (unwrap! (map-get? groups { group-id: group-id }) err-not-found))
      (current-block stacks-block-height)
    )
    (asserts! (is-eq tx-sender (get creator group)) err-unauthorized)
    (asserts! (get is-active group) err-not-found)
    (asserts! (< (get member-count group) max-group-size) err-group-full)
    (asserts! (not (is-group-member group-id new-member)) err-already-exists)
    
    (map-set group-members
      { group-id: group-id, member: new-member }
      {
        joined-at: current-block,
        rotation-count: u0,
        last-active: current-block,
        responsibility-score: u100,
        is-active: true
      }
    )
    (map-set groups
      { group-id: group-id }
      (merge group { member-count: (+ (get member-count group) u1) })
    )
    (ok true)
  )
)

(define-public (rotate-responsibility (group-id uint))
  (let
    (
      (group (unwrap! (map-get? groups { group-id: group-id }) err-not-found))
      (current-block stacks-block-height)
      (blocks-since-rotation (- current-block (get last-rotation-block group)))
      (next-member (unwrap! (get-next-member-for-rotation group-id (get current-responsible group)) err-not-found))
    )
    (asserts! (is-group-member group-id tx-sender) err-not-member)
    (asserts! (get is-active group) err-not-found)
    (asserts! (>= blocks-since-rotation rotation-interval) err-unauthorized)
    
    (map-set rotation-history
      { group-id: group-id, rotation-number: (get total-rotations group) }
      {
        from-member: (get current-responsible group),
        to-member: next-member,
        rotated-at: current-block,
        reason: "scheduled-rotation"
      }
    )
    (map-set groups
      { group-id: group-id }
      (merge group {
        current-responsible: (some next-member),
        last-rotation-block: current-block,
        total-rotations: (+ (get total-rotations group) u1)
      })
    )
    (ok next-member)
  )
)

(define-public (log-activity (group-id uint) (activity-type (string-ascii 50)) (description (string-ascii 200)))
  (let
    (
      (group (unwrap! (map-get? groups { group-id: group-id }) err-not-found))
      (member-data (unwrap! (map-get? group-members { group-id: group-id, member: tx-sender }) err-not-member))
      (new-activity-id (+ (var-get activity-counter) u1))
      (current-block stacks-block-height)
    )
    (asserts! (is-group-member group-id tx-sender) err-not-member)
    (asserts! (get is-active group) err-not-found)
    
    (map-set accountability-activities
      { activity-id: new-activity-id }
      {
        group-id: group-id,
        responsible-member: tx-sender,
        activity-type: activity-type,
        description: description,
        timestamp: current-block,
        verified-by: none
      }
    )
    (map-set group-members
      { group-id: group-id, member: tx-sender }
      (merge member-data { last-active: current-block })
    )
    (var-set activity-counter new-activity-id)
    (ok new-activity-id)
  )
)

(define-public (verify-activity (activity-id uint))
  (let
    (
      (activity (unwrap! (map-get? accountability-activities { activity-id: activity-id }) err-not-found))
      (group-id (get group-id activity))
    )
    (asserts! (is-group-member group-id tx-sender) err-not-member)
    (asserts! (not (is-eq tx-sender (get responsible-member activity))) err-unauthorized)
    
    (map-set accountability-activities
      { activity-id: activity-id }
      (merge activity { verified-by: (some tx-sender) })
    )
    (ok true)
  )
)

(define-public (update-responsibility-score (group-id uint) (member principal) (score-delta int))
  (let
    (
      (group (unwrap! (map-get? groups { group-id: group-id }) err-not-found))
      (member-data (unwrap! (map-get? group-members { group-id: group-id, member: member }) err-not-member))
      (current-score (get responsibility-score member-data))
      (new-score (if (> score-delta 0)
                    (+ current-score (to-uint score-delta))
                    (if (> current-score (to-uint (* score-delta -1)))
                        (- current-score (to-uint (* score-delta -1)))
                        u0)))
    )
    (asserts! (is-eq tx-sender (get creator group)) err-unauthorized)
    (asserts! (is-group-member group-id member) err-not-member)
    
    (map-set group-members
      { group-id: group-id, member: member }
      (merge member-data { responsibility-score: new-score })
    )
    (ok new-score)
  )
)

;; Read-Only Functions
(define-read-only (get-group (group-id uint))
  (ok (map-get? groups { group-id: group-id }))
)

(define-read-only (get-member-info (group-id uint) (member principal))
  (ok (map-get? group-members { group-id: group-id, member: member }))
)

(define-read-only (get-activity (activity-id uint))
  (ok (map-get? accountability-activities { activity-id: activity-id }))
)

(define-read-only (get-rotation-history (group-id uint) (rotation-number uint))
  (ok (map-get? rotation-history { group-id: group-id, rotation-number: rotation-number }))
)

(define-read-only (get-current-responsible (group-id uint))
  (match (map-get? groups { group-id: group-id })
    group (ok (get current-responsible group))
    err-not-found
  )
)

(define-read-only (is-rotation-due (group-id uint))
  (match (map-get? groups { group-id: group-id })
    group (ok (>= (- stacks-block-height (get last-rotation-block group)) rotation-interval))
    err-not-found
  )
)

(define-read-only (get-group-count)
  (ok (var-get group-counter))
)

(define-read-only (get-activity-count)
  (ok (var-get activity-counter))
)

