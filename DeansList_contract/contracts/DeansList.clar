;; title: DeansList
;; version: 1.0.0
;; summary: Transparent evaluation mechanics for academic achievement recognition
;;          and grant-award distribution on the Stacks blockchain.
;; description:
;;   DeansList allows students to register, evaluators (professors/institutions)
;;   to score student grant applications, and automatically disburses STX grants
;;   to students who meet configurable score thresholds. All evaluation data is
;;   stored on-chain for full transparency.

;; ============================================================
;; Constants
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

;; Error codes
(define-constant ERR-NOT-AUTHORIZED      (err u100))
(define-constant ERR-ALREADY-REGISTERED  (err u101))
(define-constant ERR-NOT-REGISTERED      (err u102))
(define-constant ERR-INVALID-SCORE       (err u103))
(define-constant ERR-INVALID-AMOUNT      (err u104))
(define-constant ERR-GRANT-NOT-FOUND     (err u105))
(define-constant ERR-ALREADY-APPLIED     (err u106))
(define-constant ERR-NOT-APPLIED         (err u107))
(define-constant ERR-GRANT-CLOSED        (err u108))
(define-constant ERR-GRANT-ACTIVE        (err u109))
(define-constant ERR-INSUFFICIENT-FUNDS  (err u110))
(define-constant ERR-ALREADY-EVALUATED   (err u111))
(define-constant ERR-ALREADY-EVALUATOR   (err u113))
(define-constant ERR-NOT-EVALUATOR       (err u114))
(define-constant ERR-SELF-EVALUATE       (err u115))
(define-constant ERR-ALREADY-DISBURSED   (err u116))
(define-constant ERR-THRESHOLD-NOT-MET   (err u117))
(define-constant ERR-INVALID-PARAM       (err u118))

;; Score bounds (0-100)
(define-constant MIN-SCORE u0)
(define-constant MAX-SCORE u100)

;; Minimum evaluations needed before a grant can be awarded
(define-constant MIN-EVALUATIONS u3)

;; Minimum average score (out of 100) to qualify for grant disbursement
(define-constant PASSING-SCORE u60)

;; ============================================================
;; Data Variables
;; ============================================================

(define-data-var next-grant-id          uint u1)
(define-data-var total-students         uint u0)
(define-data-var total-grants-disbursed uint u0)
(define-data-var total-stx-awarded      uint u0)

;; ============================================================
;; Data Maps
;; ============================================================

;; Student registry
(define-map students
  { student: principal }
  {
    name:         (string-ascii 64),
    institution:  (string-ascii 64),
    enrolled-at:  uint,   ;; stacks-block-height at registration
    total-score:  uint,   ;; cumulative score across all evaluations
    eval-count:   uint,   ;; total evaluations received
    grants-won:   uint,   ;; number of grants successfully awarded
    stx-received: uint    ;; total uSTX received from grants
  }
)

;; Approved evaluators (professors / institutions)
(define-map evaluators
  { evaluator: principal }
  {
    name:       (string-ascii 64),
    added-at:   uint,
    eval-count: uint   ;; total evaluations issued by this evaluator
  }
)

;; Grant definitions
(define-map grants
  { grant-id: uint }
  {
    title:              (string-ascii 128),
    description:        (string-ascii 256),
    amount:             uint,   ;; uSTX per recipient
    max-recipients:     uint,
    recipients-awarded: uint,
    creator:            principal,
    created-at:         uint,
    deadline:           uint,   ;; stacks-block-height deadline for applications
    is-open:            bool,
    is-funded:          bool    ;; true once STX has been deposited into the vault
  }
)

;; Per-application record for each (grant, student) pair
(define-map grant-applications
  { grant-id: uint, student: principal }
  {
    applied-at:  uint,
    total-score: uint,   ;; sum of scores from all evaluators on this application
    eval-count:  uint,   ;; number of evaluators who scored this application
    is-awarded:  bool,
    awarded-at:  uint
  }
)

;; Individual evaluator score per application - prevents double scoring
(define-map application-evaluations
  { grant-id: uint, student: principal, evaluator: principal }
  {
    score:        uint,
    comment:      (string-ascii 256),
    evaluated-at: uint
  }
)

;; STX vault balance per grant
(define-map grant-vault
  { grant-id: uint }
  { balance: uint }
)

;; ============================================================
;; Private Helpers
;; ============================================================

(define-private (is-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-evaluator (addr principal))
  (is-some (map-get? evaluators { evaluator: addr }))
)

(define-private (is-student (addr principal))
  (is-some (map-get? students { student: addr }))
)

(define-private (compute-average (total uint) (count uint))
  (if (is-eq count u0)
    u0
    (/ total count)
  )
)

;; ============================================================
;; Admin: Evaluator Management
;; ============================================================

;; Add an approved evaluator - owner only
(define-public (add-evaluator (evaluator principal) (name (string-ascii 64)))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (not (is-evaluator evaluator)) ERR-ALREADY-EVALUATOR)
    (asserts! (> (len name) u0) ERR-INVALID-PARAM)
    (map-set evaluators
      { evaluator: evaluator }
      {
        name:       name,
        added-at:   stacks-block-height,
        eval-count: u0
      }
    )
    (ok true)
  )
)

;; Remove an evaluator - owner only
(define-public (remove-evaluator (evaluator principal))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-evaluator evaluator) ERR-NOT-EVALUATOR)
    (map-delete evaluators { evaluator: evaluator })
    (ok true)
  )
)

;; ============================================================
;; Student Registration
;; ============================================================

;; Any principal can self-register as a student
(define-public (register-student
    (name        (string-ascii 64))
    (institution (string-ascii 64)))
  (begin
    (asserts! (not (is-student tx-sender)) ERR-ALREADY-REGISTERED)
    (asserts! (> (len name) u0) ERR-INVALID-PARAM)
    (asserts! (> (len institution) u0) ERR-INVALID-PARAM)
    (map-set students
      { student: tx-sender }
      {
        name:         name,
        institution:  institution,
        enrolled-at:  stacks-block-height,
        total-score:  u0,
        eval-count:   u0,
        grants-won:   u0,
        stx-received: u0
      }
    )
    (var-set total-students (+ (var-get total-students) u1))
    (ok true)
  )
)

;; ============================================================
;; Grant Lifecycle
;; ============================================================

;; Create a new grant - owner or any approved evaluator
(define-public (create-grant
    (title           (string-ascii 128))
    (description     (string-ascii 256))
    (amount          uint)
    (max-recipients  uint)
    (deadline-blocks uint))
  (let
    (
      (grant-id (var-get next-grant-id))
      (deadline (+ stacks-block-height deadline-blocks))
    )
    (asserts! (or (is-owner) (is-evaluator tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (> (len title) u0) ERR-INVALID-PARAM)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (> max-recipients u0) ERR-INVALID-PARAM)
    (asserts! (> deadline-blocks u0) ERR-INVALID-PARAM)
    (map-set grants
      { grant-id: grant-id }
      {
        title:              title,
        description:        description,
        amount:             amount,
        max-recipients:     max-recipients,
        recipients-awarded: u0,
        creator:            tx-sender,
        created-at:         stacks-block-height,
        deadline:           deadline,
        is-open:            true,
        is-funded:          false
      }
    )
    (map-set grant-vault
      { grant-id: grant-id }
      { balance: u0 }
    )
    (var-set next-grant-id (+ grant-id u1))
    (ok grant-id)
  )
)

;; Fund a grant - deposit exactly (amount * max-recipients) uSTX.
;; Only the grant creator or contract owner may fund a grant.
(define-public (fund-grant (grant-id uint))
  (let
    (
      (grant    (unwrap! (map-get? grants { grant-id: grant-id }) ERR-GRANT-NOT-FOUND))
      (required (* (get amount grant) (get max-recipients grant)))
    )
    (asserts! (get is-open grant) ERR-GRANT-CLOSED)
    (asserts! (not (get is-funded grant)) ERR-GRANT-ACTIVE)
    (asserts!
      (or (is-owner) (is-eq tx-sender (get creator grant)))
      ERR-NOT-AUTHORIZED
    )
    (asserts! (> required u0) ERR-INVALID-AMOUNT)
    (try! (stx-transfer? required tx-sender (as-contract tx-sender)))
    (map-set grants
      { grant-id: grant-id }
      (merge grant { is-funded: true })
    )
    (map-set grant-vault
      { grant-id: grant-id }
      { balance: required }
    )
    (ok true)
  )
)

;; Close a grant so no new applications are accepted.
;; Only the grant creator or contract owner may close a grant.
(define-public (close-grant (grant-id uint))
  (let
    ((grant (unwrap! (map-get? grants { grant-id: grant-id }) ERR-GRANT-NOT-FOUND)))
    (asserts!
      (or (is-owner) (is-eq tx-sender (get creator grant)))
      ERR-NOT-AUTHORIZED
    )
    (asserts! (get is-open grant) ERR-GRANT-CLOSED)
    (map-set grants
      { grant-id: grant-id }
      (merge grant { is-open: false })
    )
    (ok true)
  )
)

;; ============================================================
;; Applications
;; ============================================================

;; A registered student applies for an open grant before its deadline
(define-public (apply-for-grant (grant-id uint))
  (let
    ((grant (unwrap! (map-get? grants { grant-id: grant-id }) ERR-GRANT-NOT-FOUND)))
    (asserts! (is-student tx-sender) ERR-NOT-REGISTERED)
    (asserts! (get is-open grant) ERR-GRANT-CLOSED)
    (asserts! (<= stacks-block-height (get deadline grant)) ERR-GRANT-CLOSED)
    (asserts!
      (is-none
        (map-get? grant-applications { grant-id: grant-id, student: tx-sender })
      )
      ERR-ALREADY-APPLIED
    )
    (map-set grant-applications
      { grant-id: grant-id, student: tx-sender }
      {
        applied-at:  stacks-block-height,
        total-score: u0,
        eval-count:  u0,
        is-awarded:  false,
        awarded-at:  u0
      }
    )
    (ok true)
  )
)

;; ============================================================
;; Evaluations
;; ============================================================

;; An approved evaluator scores a student's grant application (0-100).
;; Each evaluator may only score a given application once.
;; An evaluator cannot evaluate their own application.
(define-public (evaluate-application
    (grant-id uint)
    (student  principal)
    (score    uint)
    (comment  (string-ascii 256)))
  (let
    (
      (grant
        (unwrap! (map-get? grants { grant-id: grant-id }) ERR-GRANT-NOT-FOUND)
      )
      (application
        (unwrap!
          (map-get? grant-applications { grant-id: grant-id, student: student })
          ERR-NOT-APPLIED
        )
      )
      (evaluator-data
        (unwrap! (map-get? evaluators { evaluator: tx-sender }) ERR-NOT-EVALUATOR)
      )
    )
    (asserts! (not (is-eq tx-sender student)) ERR-SELF-EVALUATE)
    (asserts! (not (get is-awarded application)) ERR-ALREADY-DISBURSED)
    (asserts! (<= score MAX-SCORE) ERR-INVALID-SCORE)
    (asserts!
      (is-none
        (map-get? application-evaluations
          { grant-id: grant-id, student: student, evaluator: tx-sender }
        )
      )
      ERR-ALREADY-EVALUATED
    )
    ;; Record the individual evaluation
    (map-set application-evaluations
      { grant-id: grant-id, student: student, evaluator: tx-sender }
      {
        score:        score,
        comment:      comment,
        evaluated-at: stacks-block-height
      }
    )
    ;; Accumulate score on the application
    (map-set grant-applications
      { grant-id: grant-id, student: student }
      (merge application
        {
          total-score: (+ (get total-score application) score),
          eval-count:  (+ (get eval-count application) u1)
        }
      )
    )
    ;; Increment the evaluator's issued-evaluation count
    (map-set evaluators
      { evaluator: tx-sender }
      (merge evaluator-data { eval-count: (+ (get eval-count evaluator-data) u1) })
    )
    ;; Update the student's global cumulative record
    (match (map-get? students { student: student })
      student-data
        (map-set students
          { student: student }
          (merge student-data
            {
              total-score: (+ (get total-score student-data) score),
              eval-count:  (+ (get eval-count student-data) u1)
            }
          )
        )
      true
    )
    (ok true)
  )
)

;; ============================================================
;; Disbursement
;; ============================================================

;; Disburse a grant to a qualifying student.
;; Callable by anyone once eligibility conditions are met:
;;   1. Grant must be funded.
;;   2. Application must not already be awarded.
;;   3. Application must have >= MIN-EVALUATIONS evaluations.
;;   4. Average score must be >= PASSING-SCORE.
;;   5. Grant must still have open recipient slots.
(define-public (disburse-grant (grant-id uint) (student principal))
  (let
    (
      (grant
        (unwrap! (map-get? grants { grant-id: grant-id }) ERR-GRANT-NOT-FOUND)
      )
      (application
        (unwrap!
          (map-get? grant-applications { grant-id: grant-id, student: student })
          ERR-NOT-APPLIED
        )
      )
      (vault
        (unwrap! (map-get? grant-vault { grant-id: grant-id }) ERR-GRANT-NOT-FOUND)
      )
      (avg-score
        (compute-average (get total-score application) (get eval-count application))
      )
      (payout (get amount grant))
    )
    (asserts! (get is-funded grant) ERR-INSUFFICIENT-FUNDS)
    (asserts! (not (get is-awarded application)) ERR-ALREADY-DISBURSED)
    (asserts! (>= (get eval-count application) MIN-EVALUATIONS) ERR-THRESHOLD-NOT-MET)
    (asserts! (>= avg-score PASSING-SCORE) ERR-THRESHOLD-NOT-MET)
    (asserts!
      (< (get recipients-awarded grant) (get max-recipients grant))
      ERR-GRANT-CLOSED
    )
    (asserts! (>= (get balance vault) payout) ERR-INSUFFICIENT-FUNDS)
    ;; Send STX from contract vault to the student
    (try! (as-contract (stx-transfer? payout tx-sender student)))
    ;; Mark application awarded
    (map-set grant-applications
      { grant-id: grant-id, student: student }
      (merge application { is-awarded: true, awarded-at: stacks-block-height })
    )
    ;; Deduct from vault
    (map-set grant-vault
      { grant-id: grant-id }
      { balance: (- (get balance vault) payout) }
    )
    ;; Increment grant's awarded-recipient counter
    (map-set grants
      { grant-id: grant-id }
      (merge grant
        { recipients-awarded: (+ (get recipients-awarded grant) u1) }
      )
    )
    ;; Update student global record
    (match (map-get? students { student: student })
      student-data
        (map-set students
          { student: student }
          (merge student-data
            {
              grants-won:   (+ (get grants-won student-data) u1),
              stx-received: (+ (get stx-received student-data) payout)
            }
          )
        )
      true
    )
    ;; Update global stats
    (var-set total-grants-disbursed (+ (var-get total-grants-disbursed) u1))
    (var-set total-stx-awarded (+ (var-get total-stx-awarded) payout))
    (ok true)
  )
)

;; Reclaim unspent vault balance for a closed grant.
;; Only the grant creator or contract owner may reclaim funds.
;; The grant must be closed (not open) before funds can be reclaimed.
(define-public (reclaim-grant-funds (grant-id uint))
  (let
    (
      (grant (unwrap! (map-get? grants { grant-id: grant-id }) ERR-GRANT-NOT-FOUND))
      (vault (unwrap! (map-get? grant-vault { grant-id: grant-id }) ERR-GRANT-NOT-FOUND))
    )
    (asserts!
      (or (is-owner) (is-eq tx-sender (get creator grant)))
      ERR-NOT-AUTHORIZED
    )
    (asserts! (not (get is-open grant)) ERR-GRANT-ACTIVE)
    (asserts! (> (get balance vault) u0) ERR-INSUFFICIENT-FUNDS)
    (try!
      (as-contract
        (stx-transfer? (get balance vault) tx-sender (get creator grant))
      )
    )
    (map-set grant-vault { grant-id: grant-id } { balance: u0 })
    (ok true)
  )
)

;; ============================================================
;; Read-Only Queries
;; ============================================================

(define-read-only (get-student (student principal))
  (map-get? students { student: student })
)

(define-read-only (get-evaluator (evaluator principal))
  (map-get? evaluators { evaluator: evaluator })
)

(define-read-only (get-grant (grant-id uint))
  (map-get? grants { grant-id: grant-id })
)

(define-read-only (get-grant-vault-balance (grant-id uint))
  (match (map-get? grant-vault { grant-id: grant-id })
    vault (ok (get balance vault))
    ERR-GRANT-NOT-FOUND
  )
)

(define-read-only (get-application (grant-id uint) (student principal))
  (map-get? grant-applications { grant-id: grant-id, student: student })
)

(define-read-only (get-evaluation
    (grant-id  uint)
    (student   principal)
    (evaluator principal))
  (map-get? application-evaluations
    { grant-id: grant-id, student: student, evaluator: evaluator }
  )
)

;; Returns the current average score for a given application
(define-read-only (get-application-average-score (grant-id uint) (student principal))
  (match (map-get? grant-applications { grant-id: grant-id, student: student })
    app (ok (compute-average (get total-score app) (get eval-count app)))
    ERR-NOT-APPLIED
  )
)

;; Returns the global average score for a student across all evaluations
(define-read-only (get-student-global-average (student principal))
  (match (map-get? students { student: student })
    s (ok (compute-average (get total-score s) (get eval-count s)))
    ERR-NOT-REGISTERED
  )
)

;; Returns true if a student's application currently meets all disbursement criteria
(define-read-only (is-application-eligible (grant-id uint) (student principal))
  (match (map-get? grant-applications { grant-id: grant-id, student: student })
    app
      (ok
        (and
          (>= (get eval-count app) MIN-EVALUATIONS)
          (>= (compute-average (get total-score app) (get eval-count app)) PASSING-SCORE)
          (not (get is-awarded app))
        )
      )
    ERR-NOT-APPLIED
  )
)

;; Returns global contract statistics
(define-read-only (get-contract-stats)
  {
    total-students:         (var-get total-students),
    total-grants-disbursed: (var-get total-grants-disbursed),
    total-stx-awarded:      (var-get total-stx-awarded),
    next-grant-id:          (var-get next-grant-id)
  }
)

;; Returns the configurable thresholds used by the contract
(define-read-only (get-constants)
  {
    min-evaluations: MIN-EVALUATIONS,
    passing-score:   PASSING-SCORE,
    max-score:       MAX-SCORE,
    min-score:       MIN-SCORE
  }
)
