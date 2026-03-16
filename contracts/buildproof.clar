;; BuildProof - Blockchain Housing Project Tracker
;; A decentralized construction progress monitoring system

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-not-authorized (err u100))
(define-constant err-project-not-found (err u101))
(define-constant err-milestone-not-found (err u102))
(define-constant err-invalid-status (err u103))
(define-constant err-already-verified (err u104))
(define-constant err-milestone-incomplete (err u105))
(define-constant err-insufficient-verifications (err u106))
(define-constant err-invalid-budget (err u107))
(define-constant err-budget-exceeded (err u108))
(define-constant err-invalid-milestone-id (err u109))
(define-constant err-duplicate-verification (err u110))
(define-constant err-report-not-found (err u111))
(define-constant err-invalid-project-id (err u112))

;; Project status types
(define-constant status-planning u0)
(define-constant status-active u1)
(define-constant status-suspended u2)
(define-constant status-completed u3)
(define-constant status-cancelled u4)

;; Data Variables
(define-data-var project-counter uint u0)
(define-data-var milestone-counter uint u0)
(define-data-var report-counter uint u0)

;; Data Maps

;; Projects storage
(define-map projects
  { project-id: uint }
  {
    owner: principal,
    name: (string-ascii 100),
    location: (string-ascii 200),
    total-budget: uint,
    spent-budget: uint,
    start-block: uint,
    target-completion-block: uint,
    actual-completion-block: (optional uint),
    status: uint,
    total-milestones: uint,
    completed-milestones: uint,
    created-at: uint
  }
)

;; Milestones storage
(define-map milestones
  { project-id: uint, milestone-id: uint }
  {
    name: (string-ascii 100),
    description: (string-ascii 500),
    allocated-budget: uint,
    spent-budget: uint,
    target-completion-block: uint,
    actual-completion-block: (optional uint),
    is-completed: bool,
    verification-threshold: uint,
    verification-count: uint,
    created-at: uint
  }
)

;; Progress reports storage
(define-map progress-reports
  { report-id: uint }
  {
    project-id: uint,
    milestone-id: uint,
    reporter: principal,
    description: (string-ascii 1000),
    completion-percentage: uint,
    submitted-at: uint
  }
)

;; Verifications storage
(define-map verifications
  { project-id: uint, milestone-id: uint, verifier: principal }
  {
    verified: bool,
    verified-at: uint,
    notes: (string-ascii 500)
  }
)

;; Project stakeholders - role-based access
(define-map project-stakeholders
  { project-id: uint, stakeholder: principal }
  {
    role: (string-ascii 20),
    added-at: uint,
    added-by: principal
  }
)

;; Budget transactions ledger
(define-map budget-transactions
  { project-id: uint, transaction-id: uint }
  {
    milestone-id: uint,
    amount: uint,
    description: (string-ascii 200),
    recorded-by: principal,
    recorded-at: uint
  }
)

;; Transaction counter per project
(define-map project-transaction-counters
  { project-id: uint }
  { counter: uint }
)

;; Private Functions

(define-private (is-project-owner (project-id uint) (user principal))
  (match (map-get? projects { project-id: project-id })
    project (is-eq (get owner project) user)
    false
  )
)

(define-private (is-stakeholder (project-id uint) (user principal))
  (is-some (map-get? project-stakeholders { project-id: project-id, stakeholder: user }))
)

(define-private (increment-project-counter)
  (let ((current (var-get project-counter)))
    (var-set project-counter (+ current u1))
    current
  )
)

(define-private (increment-milestone-counter)
  (let ((current (var-get milestone-counter)))
    (var-set milestone-counter (+ current u1))
    current
  )
)

(define-private (increment-report-counter)
  (let ((current (var-get report-counter)))
    (var-set report-counter (+ current u1))
    current
  )
)

;; Public Functions

;; Register a new housing project
(define-public (register-project 
    (name (string-ascii 100))
    (location (string-ascii 200))
    (total-budget uint)
    (target-completion-block uint)
  )
  (let 
    (
      (project-id (increment-project-counter))
    )
    (map-set projects
      { project-id: project-id }
      {
        owner: tx-sender,
        name: name,
        location: location,
        total-budget: total-budget,
        spent-budget: u0,
        start-block: stacks-block-height,
        target-completion-block: target-completion-block,
        actual-completion-block: none,
        status: status-planning,
        total-milestones: u0,
        completed-milestones: u0,
        created-at: stacks-block-height
      }
    )
    (map-set project-stakeholders
      { project-id: project-id, stakeholder: tx-sender }
      {
        role: "owner",
        added-at: stacks-block-height,
        added-by: tx-sender
      }
    )
    (ok project-id)
  )
)

;; Add a stakeholder to a project
(define-public (add-project-stakeholder
    (project-id uint)
    (stakeholder principal)
    (role (string-ascii 20))
  )
  (begin
    (asserts! (is-project-owner project-id tx-sender) err-not-authorized)
    (asserts! (is-some (map-get? projects { project-id: project-id })) err-project-not-found)
    (ok (map-set project-stakeholders
      { project-id: project-id, stakeholder: stakeholder }
      {
        role: role,
        added-at: stacks-block-height,
        added-by: tx-sender
      }
    ))
  )
)

;; Update project status
(define-public (update-project-status (project-id uint) (new-status uint))
  (let
    (
      (project (unwrap! (map-get? projects { project-id: project-id }) err-project-not-found))
    )
    (asserts! (is-project-owner project-id tx-sender) err-not-authorized)
    (asserts! (<= new-status status-cancelled) err-invalid-status)
    (ok (map-set projects
      { project-id: project-id }
      (merge project { 
        status: new-status,
        actual-completion-block: (if (is-eq new-status status-completed) 
          (some stacks-block-height) 
          (get actual-completion-block project)
        )
      })
    ))
  )
)

;; Create a milestone for a project
(define-public (create-milestone
    (project-id uint)
    (name (string-ascii 100))
    (description (string-ascii 500))
    (allocated-budget uint)
    (target-completion-block uint)
    (verification-threshold uint)
  )
  (let
    (
      (project (unwrap! (map-get? projects { project-id: project-id }) err-project-not-found))
      (milestone-id (+ (get total-milestones project) u1))
    )
    (asserts! (is-project-owner project-id tx-sender) err-not-authorized)
    (asserts! (<= (+ (get spent-budget project) allocated-budget) (get total-budget project)) err-budget-exceeded)
    (map-set milestones
      { project-id: project-id, milestone-id: milestone-id }
      {
        name: name,
        description: description,
        allocated-budget: allocated-budget,
        spent-budget: u0,
        target-completion-block: target-completion-block,
        actual-completion-block: none,
        is-completed: false,
        verification-threshold: verification-threshold,
        verification-count: u0,
        created-at: stacks-block-height
      }
    )
    (ok (map-set projects
      { project-id: project-id }
      (merge project { total-milestones: milestone-id })
    ))
  )
)

;; Submit a progress report
(define-public (submit-progress-report
    (project-id uint)
    (milestone-id uint)
    (description (string-ascii 1000))
    (completion-percentage uint)
  )
  (let
    (
      (report-id (increment-report-counter))
    )
    (asserts! (is-some (map-get? projects { project-id: project-id })) err-project-not-found)
    (asserts! (is-some (map-get? milestones { project-id: project-id, milestone-id: milestone-id })) err-milestone-not-found)
    (asserts! (or (is-project-owner project-id tx-sender) (is-stakeholder project-id tx-sender)) err-not-authorized)
    (asserts! (<= completion-percentage u100) err-invalid-status)
    (map-set progress-reports
      { report-id: report-id }
      {
        project-id: project-id,
        milestone-id: milestone-id,
        reporter: tx-sender,
        description: description,
        completion-percentage: completion-percentage,
        submitted-at: stacks-block-height
      }
    )
    (ok report-id)
  )
)

;; Verify a milestone
(define-public (verify-milestone
    (project-id uint)
    (milestone-id uint)
    (notes (string-ascii 500))
  )
  (let
    (
      (milestone (unwrap! (map-get? milestones { project-id: project-id, milestone-id: milestone-id }) err-milestone-not-found))
      (existing-verification (map-get? verifications { project-id: project-id, milestone-id: milestone-id, verifier: tx-sender }))
    )
    (asserts! (is-some (map-get? projects { project-id: project-id })) err-project-not-found)
    (asserts! (is-stakeholder project-id tx-sender) err-not-authorized)
    (asserts! (is-none existing-verification) err-duplicate-verification)
    (map-set verifications
      { project-id: project-id, milestone-id: milestone-id, verifier: tx-sender }
      {
        verified: true,
        verified-at: stacks-block-height,
        notes: notes
      }
    )
    (ok (map-set milestones
      { project-id: project-id, milestone-id: milestone-id }
      (merge milestone { verification-count: (+ (get verification-count milestone) u1) })
    ))
  )
)

;; Complete a milestone after sufficient verifications
(define-public (complete-milestone (project-id uint) (milestone-id uint))
  (let
    (
      (project (unwrap! (map-get? projects { project-id: project-id }) err-project-not-found))
      (milestone (unwrap! (map-get? milestones { project-id: project-id, milestone-id: milestone-id }) err-milestone-not-found))
    )
    (asserts! (is-project-owner project-id tx-sender) err-not-authorized)
    (asserts! (not (get is-completed milestone)) err-already-verified)
    (asserts! (>= (get verification-count milestone) (get verification-threshold milestone)) err-insufficient-verifications)
    (map-set milestones
      { project-id: project-id, milestone-id: milestone-id }
      (merge milestone { 
        is-completed: true,
        actual-completion-block: (some stacks-block-height)
      })
    )
    (ok (map-set projects
      { project-id: project-id }
      (merge project { completed-milestones: (+ (get completed-milestones project) u1) })
    ))
  )
)

;; Record a payment/budget transaction
(define-public (record-payment
    (project-id uint)
    (milestone-id uint)
    (amount uint)
    (description (string-ascii 200))
  )
  (let
    (
      (project (unwrap! (map-get? projects { project-id: project-id }) err-project-not-found))
      (milestone (unwrap! (map-get? milestones { project-id: project-id, milestone-id: milestone-id }) err-milestone-not-found))
      (tx-counter (default-to { counter: u0 } (map-get? project-transaction-counters { project-id: project-id })))
      (new-tx-id (+ (get counter tx-counter) u1))
    )
    (asserts! (is-project-owner project-id tx-sender) err-not-authorized)
    (asserts! (<= (+ (get spent-budget project) amount) (get total-budget project)) err-budget-exceeded)
    (asserts! (<= (+ (get spent-budget milestone) amount) (get allocated-budget milestone)) err-budget-exceeded)
    (map-set budget-transactions
      { project-id: project-id, transaction-id: new-tx-id }
      {
        milestone-id: milestone-id,
        amount: amount,
        description: description,
        recorded-by: tx-sender,
        recorded-at: stacks-block-height
      }
    )
    (map-set project-transaction-counters
      { project-id: project-id }
      { counter: new-tx-id }
    )
    (map-set projects
      { project-id: project-id }
      (merge project { spent-budget: (+ (get spent-budget project) amount) })
    )
    (ok (map-set milestones
      { project-id: project-id, milestone-id: milestone-id }
      (merge milestone { spent-budget: (+ (get spent-budget milestone) amount) })
    ))
  )
)

;; Read-only Functions

;; Get project details
(define-read-only (get-project-details (project-id uint))
  (ok (unwrap! (map-get? projects { project-id: project-id }) err-project-not-found))
)

;; Get milestone details
(define-read-only (get-milestone-details (project-id uint) (milestone-id uint))
  (ok (unwrap! (map-get? milestones { project-id: project-id, milestone-id: milestone-id }) err-milestone-not-found))
)

;; Get progress report
(define-read-only (get-progress-report (report-id uint))
  (ok (unwrap! (map-get? progress-reports { report-id: report-id }) err-report-not-found))
)

;; Get verification status
(define-read-only (get-verification-status (project-id uint) (milestone-id uint) (verifier principal))
  (ok (map-get? verifications { project-id: project-id, milestone-id: milestone-id, verifier: verifier }))
)

;; Get stakeholder role
(define-read-only (get-stakeholder-role (project-id uint) (stakeholder principal))
  (ok (map-get? project-stakeholders { project-id: project-id, stakeholder: stakeholder }))
)

;; Calculate project completion percentage
(define-read-only (get-project-completion-percentage (project-id uint))
  (let
    (
      (project (unwrap! (map-get? projects { project-id: project-id }) err-project-not-found))
      (total (get total-milestones project))
      (completed (get completed-milestones project))
    )
    (if (is-eq total u0)
      (ok u0)
      (ok (/ (* completed u100) total))
    )
  )
)

;; Get budget utilization percentage
(define-read-only (get-budget-utilization (project-id uint))
  (let
    (
      (project (unwrap! (map-get? projects { project-id: project-id }) err-project-not-found))
      (total (get total-budget project))
      (spent (get spent-budget project))
    )
    (if (is-eq total u0)
      (ok u0)
      (ok (/ (* spent u100) total))
    )
  )
)

;; Get current counters
(define-read-only (get-project-counter)
  (ok (var-get project-counter))
)

(define-read-only (get-milestone-counter)
  (ok (var-get milestone-counter))
)

(define-read-only (get-report-counter)
  (ok (var-get report-counter))
)

;; Get budget transaction
(define-read-only (get-budget-transaction (project-id uint) (transaction-id uint))
  (ok (map-get? budget-transactions { project-id: project-id, transaction-id: transaction-id }))
)

;; title: buildproof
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

