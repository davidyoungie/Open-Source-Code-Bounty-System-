;; Open Source Code Bounty System Smart Contract
;; A decentralized platform for creating and managing code bounties

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-bounty-closed (err u105))
(define-constant err-bounty-expired (err u106))
(define-constant err-submission-exists (err u107))
(define-constant err-invalid-status (err u108))
(define-constant err-insufficient-funds (err u109))
(define-constant err-deadline-passed (err u110))
(define-constant err-no-submissions (err u111))

;; Data Variables
(define-data-var bounty-nonce uint u0)
(define-data-var submission-nonce uint u0)
(define-data-var platform-fee-percentage uint u5) ;; 5% platform fee

;; Bounty Status: 0=Open, 1=InReview, 2=Completed, 3=Cancelled
;; Submission Status: 0=Pending, 1=Approved, 2=Rejected

;; Data Maps
(define-map bounties
  uint
  {
    creator: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    reward-amount: uint,
    deadline: uint, ;; Unix timestamp
    status: uint,
    winner: (optional principal),
    created-at: uint
  }
)

(define-map submissions
  uint
  {
    bounty-id: uint,
    submitter: principal,
    submission-url: (string-ascii 200),
    description: (string-ascii 300),
    status: uint,
    submitted-at: uint
  }
)

(define-map bounty-submissions
  { bounty-id: uint, submitter: principal }
  uint
)

(define-map user-bounties
  principal
  (list 100 uint)
)

(define-map user-submissions
  principal
  (list 100 uint)
)

;; Read-only functions
(define-read-only (get-bounty (bounty-id uint))
  (map-get? bounties bounty-id)
)

(define-read-only (get-submission (submission-id uint))
  (map-get? submissions submission-id)
)

(define-read-only (get-platform-fee-percentage)
  (var-get platform-fee-percentage)
)

(define-read-only (get-bounty-nonce)
  (var-get bounty-nonce)
)

(define-read-only (get-user-bounties (user principal))
  (default-to (list) (map-get? user-bounties user))
)

(define-read-only (get-user-submissions (user principal))
  (default-to (list) (map-get? user-submissions user))
)

(define-read-only (has-user-submitted (bounty-id uint) (user principal))
  (is-some (map-get? bounty-submissions { bounty-id: bounty-id, submitter: user }))
)

;; Private functions
(define-private (calculate-platform-fee (amount uint))
  (/ (* amount (var-get platform-fee-percentage)) u100)
)

(define-private (add-to-user-bounties (user principal) (bounty-id uint))
  (let
    (
      (current-list (default-to (list) (map-get? user-bounties user)))
    )
    (map-set user-bounties user (unwrap-panic (as-max-len? (append current-list bounty-id) u100)))
  )
)

(define-private (add-to-user-submissions (user principal) (submission-id uint))
  (let
    (
      (current-list (default-to (list) (map-get? user-submissions user)))
    )
    (map-set user-submissions user (unwrap-panic (as-max-len? (append current-list submission-id) u100)))
  )
)

;; Public functions

;; Create a new bounty
(define-public (create-bounty 
    (title (string-ascii 100))
    (description (string-ascii 500))
    (reward-amount uint)
    (deadline uint))
  (let
    (
      (bounty-id (var-get bounty-nonce))
      (current-time (unwrap-panic (get-stacks-block-info? time u0)))
    )
    (asserts! (> reward-amount u0) err-invalid-amount)
    (asserts! (> deadline current-time) err-deadline-passed)
    
    ;; Transfer funds to contract
    (try! (stx-transfer? reward-amount tx-sender (as-contract tx-sender)))
    
    ;; Create bounty
    (map-set bounties bounty-id
      {
        creator: tx-sender,
        title: title,
        description: description,
        reward-amount: reward-amount,
        deadline: deadline,
        status: u0,
        winner: none,
        created-at: current-time
      }
    )
    
    ;; Update user's bounty list
    (add-to-user-bounties tx-sender bounty-id)
    
    ;; Increment nonce
    (var-set bounty-nonce (+ bounty-id u1))
    
    (ok bounty-id)
  )
)

;; Submit a solution to a bounty
(define-public (submit-solution
    (bounty-id uint)
    (submission-url (string-ascii 200))
    (description (string-ascii 300)))
  (let
    (
      (bounty (unwrap! (map-get? bounties bounty-id) err-not-found))
      (submission-id (var-get submission-nonce))
      (current-time (unwrap-panic (get-stacks-block-info? time u0)))
    )
    ;; Validations
    (asserts! (is-eq (get status bounty) u0) err-bounty-closed)
    (asserts! (< current-time (get deadline bounty)) err-bounty-expired)
    (asserts! (not (has-user-submitted bounty-id tx-sender)) err-submission-exists)
    
    ;; Create submission
    (map-set submissions submission-id
      {
        bounty-id: bounty-id,
        submitter: tx-sender,
        submission-url: submission-url,
        description: description,
        status: u0,
        submitted-at: current-time
      }
    )
    
    ;; Map submission to bounty and user
    (map-set bounty-submissions 
      { bounty-id: bounty-id, submitter: tx-sender }
      submission-id
    )
    
    ;; Update user's submission list
    (add-to-user-submissions tx-sender submission-id)
    
    ;; Increment nonce
    (var-set submission-nonce (+ submission-id u1))
    
    (ok submission-id)
  )
)

;; Approve a submission and award bounty
(define-public (approve-submission (submission-id uint))
  (let
    (
      (submission (unwrap! (map-get? submissions submission-id) err-not-found))
      (bounty (unwrap! (map-get? bounties (get bounty-id submission)) err-not-found))
      (reward (get reward-amount bounty))
      (platform-fee (calculate-platform-fee reward))
      (winner-payment (- reward platform-fee))
    )
    ;; Only bounty creator can approve
    (asserts! (is-eq tx-sender (get creator bounty)) err-unauthorized)
    (asserts! (is-eq (get status bounty) u0) err-bounty-closed)
    (asserts! (is-eq (get status submission) u0) err-invalid-status)
    
    ;; Update submission status
    (map-set submissions submission-id
      (merge submission { status: u1 })
    )
    
    ;; Update bounty status
    (map-set bounties (get bounty-id submission)
      (merge bounty { 
        status: u2,
        winner: (some (get submitter submission))
      })
    )
    
    ;; Transfer reward to winner
    (try! (as-contract (stx-transfer? winner-payment tx-sender (get submitter submission))))
    
    ;; Transfer platform fee to contract owner
    (try! (as-contract (stx-transfer? platform-fee tx-sender contract-owner)))
    
    (ok true)
  )
)

;; Reject a submission
(define-public (reject-submission (submission-id uint))
  (let
    (
      (submission (unwrap! (map-get? submissions submission-id) err-not-found))
      (bounty (unwrap! (map-get? bounties (get bounty-id submission)) err-not-found))
    )
    ;; Only bounty creator can reject
    (asserts! (is-eq tx-sender (get creator bounty)) err-unauthorized)
    (asserts! (is-eq (get status submission) u0) err-invalid-status)
    
    ;; Update submission status
    (map-set submissions submission-id
      (merge submission { status: u2 })
    )
    
    (ok true)
  )
)

;; Cancel a bounty and refund
(define-public (cancel-bounty (bounty-id uint))
  (let
    (
      (bounty (unwrap! (map-get? bounties bounty-id) err-not-found))
      (current-time (unwrap-panic (get-stacks-block-info? time u0)))
    )
    ;; Only creator can cancel
    (asserts! (is-eq tx-sender (get creator bounty)) err-unauthorized)
    ;; Can only cancel open bounties
    (asserts! (is-eq (get status bounty) u0) err-bounty-closed)
    ;; Can only cancel after deadline has passed
    (asserts! (>= current-time (get deadline bounty)) err-deadline-passed)
    
    ;; Update bounty status
    (map-set bounties bounty-id
      (merge bounty { status: u3 })
    )
    
    ;; Refund the creator
    (try! (as-contract (stx-transfer? (get reward-amount bounty) tx-sender (get creator bounty))))
    
    (ok true)
  )
)

;; Update platform fee (owner only)
(define-public (set-platform-fee (new-fee uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-fee u20) err-invalid-amount) ;; Max 20%
    (var-set platform-fee-percentage new-fee)
    (ok true)
  )
)