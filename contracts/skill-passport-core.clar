;; Blockchain-Verified Digital Skill Passport
;; A decentralized credential management system for storing and verifying educational certificates

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-INVALID-ISSUER (err u101))
(define-constant ERR-CERTIFICATE-NOT-FOUND (err u102))
(define-constant ERR-ALREADY-ENDORSED (err u103))
(define-constant ERR-CANNOT-SELF-ENDORSE (err u104))
(define-constant ERR-INVALID-PARAMETERS (err u105))
(define-constant ERR-CERTIFICATE-EXPIRED (err u106))
(define-constant ERR-ISSUER-ALREADY-EXISTS (err u107))
(define-constant ERR-ISSUER-NOT-FOUND (err u108))
(define-constant ERR-CERTIFICATE-REVOKED (err u109))

;; Credential types
(define-constant CREDENTIAL-TYPE-COURSE u1)
(define-constant CREDENTIAL-TYPE-CERTIFICATION u2)
(define-constant CREDENTIAL-TYPE-SKILL-BADGE u3)
(define-constant CREDENTIAL-TYPE-ACHIEVEMENT u4)

;; Data Variables
(define-data-var certificate-id-nonce uint u0)
(define-data-var total-certificates-issued uint u0)
(define-data-var total-issuers uint u0)

;; Data Maps

;; Certificate storage
(define-map certificates
  { certificate-id: uint }
  {
    owner: principal,
    issuer: principal,
    title: (string-ascii 256),
    credential-type: uint,
    issued-at: uint,
    expires-at: uint,
    is-verified: bool,
    is-revoked: bool,
    is-public: bool,
    metadata-hash: (string-ascii 64)
  }
)

;; Authorized issuers
(define-map authorized-issuers
  { issuer: principal }
  {
    organization-name: (string-ascii 128),
    is-active: bool,
    registered-at: uint,
    total-issued: uint
  }
)

;; User certificate ownership tracking
(define-map user-certificate-list
  { owner: principal, index: uint }
  { certificate-id: uint }
)

(define-map user-certificate-count
  { owner: principal }
  { count: uint }
)

;; Certificate endorsements
(define-map certificate-endorsements
  { certificate-id: uint, endorser: principal }
  { endorsed-at: uint }
)

(define-map certificate-endorsement-count
  { certificate-id: uint }
  { count: uint }
)

;; User statistics
(define-map user-stats
  { user: principal }
  {
    total-certificates: uint,
    active-certificates: uint,
    total-endorsements-received: uint
  }
)

;; Read-only functions

(define-read-only (get-certificate-details (certificate-id uint))
  (map-get? certificates { certificate-id: certificate-id })
)

(define-read-only (get-issuer-info (issuer principal))
  (map-get? authorized-issuers { issuer: issuer })
)

(define-read-only (is-authorized-issuer (issuer principal))
  (match (map-get? authorized-issuers { issuer: issuer })
    issuer-data (get is-active issuer-data)
    false
  )
)

(define-read-only (get-user-certificate-count (owner principal))
  (default-to { count: u0 }
    (map-get? user-certificate-count { owner: owner })
  )
)

(define-read-only (get-user-certificate-at-index (owner principal) (index uint))
  (map-get? user-certificate-list { owner: owner, index: index })
)

(define-read-only (get-endorsement-count (certificate-id uint))
  (default-to { count: u0 }
    (map-get? certificate-endorsement-count { certificate-id: certificate-id })
  )
)

(define-read-only (has-endorsed (certificate-id uint) (endorser principal))
  (is-some (map-get? certificate-endorsements { certificate-id: certificate-id, endorser: endorser }))
)

(define-read-only (get-user-stats (user principal))
  (default-to { total-certificates: u0, active-certificates: u0, total-endorsements-received: u0 }
    (map-get? user-stats { user: user })
  )
)

(define-read-only (get-total-certificates)
  (var-get total-certificates-issued)
)

(define-read-only (get-total-issuers)
  (var-get total-issuers)
)

(define-read-only (check-certificate-validity (certificate-id uint))
  (match (map-get? certificates { certificate-id: certificate-id })
    cert
    (let
      (
        (current-time stacks-block-height)
        (is-expired (> current-time (get expires-at cert)))
        (is-revoked (get is-revoked cert))
      )
      (ok {
        exists: true,
        is-valid: (and (not is-expired) (not is-revoked)),
        is-expired: is-expired,
        is-revoked: is-revoked,
        is-verified: (get is-verified cert)
      })
    )
    (ok { exists: false, is-valid: false, is-expired: false, is-revoked: false, is-verified: false })
  )
)

(define-read-only (verify-certificate (certificate-id uint) (claimed-owner principal))
  (match (map-get? certificates { certificate-id: certificate-id })
    cert
    (let
      (
        (is-owner (is-eq (get owner cert) claimed-owner))
        (validity-check (unwrap-panic (check-certificate-validity certificate-id)))
      )
      (ok {
        is-authentic: is-owner,
        is-valid: (get is-valid validity-check),
        issuer: (get issuer cert),
        issued-at: (get issued-at cert)
      })
    )
    ERR-CERTIFICATE-NOT-FOUND
  )
)

;; Private functions

(define-private (increment-user-certificate-count (owner principal))
  (let
    (
      (current-count (get count (get-user-certificate-count owner)))
    )
    (map-set user-certificate-count
      { owner: owner }
      { count: (+ current-count u1) }
    )
    current-count
  )
)

(define-private (update-user-stats (user principal) (increment-total bool) (increment-active bool))
  (let
    (
      (current-stats (get-user-stats user))
      (new-total (if increment-total (+ (get total-certificates current-stats) u1) (get total-certificates current-stats)))
      (new-active (if increment-active (+ (get active-certificates current-stats) u1) (get active-certificates current-stats)))
    )
    (map-set user-stats
      { user: user }
      {
        total-certificates: new-total,
        active-certificates: new-active,
        total-endorsements-received: (get total-endorsements-received current-stats)
      }
    )
  )
)

(define-private (increment-issuer-issued-count (issuer principal))
  (match (map-get? authorized-issuers { issuer: issuer })
    issuer-data
    (map-set authorized-issuers
      { issuer: issuer }
      (merge issuer-data { total-issued: (+ (get total-issued issuer-data) u1) })
    )
    false
  )
)

;; Public functions

;; Administrative functions

(define-public (authorize-issuer (issuer principal) (organization-name (string-ascii 128)))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (map-get? authorized-issuers { issuer: issuer })) ERR-ISSUER-ALREADY-EXISTS)
    (map-set authorized-issuers
      { issuer: issuer }
      {
        organization-name: organization-name,
        is-active: true,
        registered-at: stacks-block-height,
        total-issued: u0
      }
    )
    (var-set total-issuers (+ (var-get total-issuers) u1))
    (ok true)
  )
)

(define-public (revoke-issuer (issuer principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (match (map-get? authorized-issuers { issuer: issuer })
      issuer-data
      (begin
        (map-set authorized-issuers
          { issuer: issuer }
          (merge issuer-data { is-active: false })
        )
        (ok true)
      )
      ERR-ISSUER-NOT-FOUND
    )
  )
)

(define-public (reactivate-issuer (issuer principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (match (map-get? authorized-issuers { issuer: issuer })
      issuer-data
      (begin
        (map-set authorized-issuers
          { issuer: issuer }
          (merge issuer-data { is-active: true })
        )
        (ok true)
      )
      ERR-ISSUER-NOT-FOUND
    )
  )
)

;; Certificate issuance

(define-public (issue-certificate 
  (recipient principal)
  (title (string-ascii 256))
  (credential-type uint)
  (expires-at uint)
  (metadata-hash (string-ascii 64))
)
  (let
    (
      (new-certificate-id (+ (var-get certificate-id-nonce) u1))
      (user-index (increment-user-certificate-count recipient))
    )
    (asserts! (is-authorized-issuer tx-sender) ERR-INVALID-ISSUER)
    (asserts! (> expires-at stacks-block-height) ERR-INVALID-PARAMETERS)
    (asserts! (or 
      (is-eq credential-type CREDENTIAL-TYPE-COURSE)
      (is-eq credential-type CREDENTIAL-TYPE-CERTIFICATION)
      (is-eq credential-type CREDENTIAL-TYPE-SKILL-BADGE)
      (is-eq credential-type CREDENTIAL-TYPE-ACHIEVEMENT)
    ) ERR-INVALID-PARAMETERS)
    
    (map-set certificates
      { certificate-id: new-certificate-id }
      {
        owner: recipient,
        issuer: tx-sender,
        title: title,
        credential-type: credential-type,
        issued-at: stacks-block-height,
        expires-at: expires-at,
        is-verified: true,
        is-revoked: false,
        is-public: true,
        metadata-hash: metadata-hash
      }
    )
    
    (map-set user-certificate-list
      { owner: recipient, index: user-index }
      { certificate-id: new-certificate-id }
    )
    
    (var-set certificate-id-nonce new-certificate-id)
    (var-set total-certificates-issued (+ (var-get total-certificates-issued) u1))
    (increment-issuer-issued-count tx-sender)
    (update-user-stats recipient true true)
    
    (ok new-certificate-id)
  )
)

(define-public (issue-bulk-certificates
  (recipient principal)
  (title-1 (string-ascii 256))
  (title-2 (string-ascii 256))
  (credential-type uint)
  (expires-at uint)
  (metadata-hash (string-ascii 64))
)
  (begin
    (asserts! (is-authorized-issuer tx-sender) ERR-INVALID-ISSUER)
    (let
      (
        (cert-1 (try! (issue-certificate recipient title-1 credential-type expires-at metadata-hash)))
        (cert-2 (try! (issue-certificate recipient title-2 credential-type expires-at metadata-hash)))
      )
      (ok { certificate-id-1: cert-1, certificate-id-2: cert-2 })
    )
  )
)

;; Certificate management

(define-public (update-certificate-visibility (certificate-id uint) (is-public bool))
  (match (map-get? certificates { certificate-id: certificate-id })
    cert
    (begin
      (asserts! (is-eq tx-sender (get owner cert)) ERR-NOT-AUTHORIZED)
      (map-set certificates
        { certificate-id: certificate-id }
        (merge cert { is-public: is-public })
      )
      (ok true)
    )
    ERR-CERTIFICATE-NOT-FOUND
  )
)

(define-public (revoke-certificate (certificate-id uint))
  (match (map-get? certificates { certificate-id: certificate-id })
    cert
    (begin
      (asserts! (or (is-eq tx-sender (get issuer cert)) (is-eq tx-sender CONTRACT-OWNER)) ERR-NOT-AUTHORIZED)
      (map-set certificates
        { certificate-id: certificate-id }
        (merge cert { is-revoked: true })
      )
      (ok true)
    )
    ERR-CERTIFICATE-NOT-FOUND
  )
)

(define-public (mark-certificate-verified (certificate-id uint))
  (match (map-get? certificates { certificate-id: certificate-id })
    cert
    (begin
      (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
      (map-set certificates
        { certificate-id: certificate-id }
        (merge cert { is-verified: true })
      )
      (ok true)
    )
    ERR-CERTIFICATE-NOT-FOUND
  )
)

;; Endorsement system

(define-public (endorse-certificate (certificate-id uint))
  (match (map-get? certificates { certificate-id: certificate-id })
    cert
    (let
      (
        (certificate-owner (get owner cert))
        (current-endorsement-count (get count (get-endorsement-count certificate-id)))
        (owner-stats (get-user-stats certificate-owner))
      )
      (asserts! (not (is-eq tx-sender certificate-owner)) ERR-CANNOT-SELF-ENDORSE)
      (asserts! (not (has-endorsed certificate-id tx-sender)) ERR-ALREADY-ENDORSED)
      (asserts! (not (get is-revoked cert)) ERR-CERTIFICATE-REVOKED)
      
      (map-set certificate-endorsements
        { certificate-id: certificate-id, endorser: tx-sender }
        { endorsed-at: stacks-block-height }
      )
      
      (map-set certificate-endorsement-count
        { certificate-id: certificate-id }
        { count: (+ current-endorsement-count u1) }
      )
      
      (map-set user-stats
        { user: certificate-owner }
        (merge owner-stats { total-endorsements-received: (+ (get total-endorsements-received owner-stats) u1) })
      )
      
      (ok true)
    )
    ERR-CERTIFICATE-NOT-FOUND
  )
)

(define-public (remove-endorsement (certificate-id uint))
  (match (map-get? certificate-endorsements { certificate-id: certificate-id, endorser: tx-sender })
    endorsement-data
    (let
      (
        (cert (unwrap! (map-get? certificates { certificate-id: certificate-id }) ERR-CERTIFICATE-NOT-FOUND))
        (certificate-owner (get owner cert))
        (current-endorsement-count (get count (get-endorsement-count certificate-id)))
        (owner-stats (get-user-stats certificate-owner))
      )
      (map-delete certificate-endorsements { certificate-id: certificate-id, endorser: tx-sender })
      
      (map-set certificate-endorsement-count
        { certificate-id: certificate-id }
        { count: (if (> current-endorsement-count u0) (- current-endorsement-count u1) u0) }
      )
      
      (map-set user-stats
        { user: certificate-owner }
        (merge owner-stats { 
          total-endorsements-received: (if (> (get total-endorsements-received owner-stats) u0) 
            (- (get total-endorsements-received owner-stats) u1) 
            u0
          ) 
        })
      )
      
      (ok true)
    )
    ERR-ALREADY-ENDORSED
  )
)

;; Query functions for certificate lists

(define-read-only (get-user-certificates (owner principal) (start-index uint) (limit uint))
  (let
    (
      (total-count (get count (get-user-certificate-count owner)))
      (end-index (if (< (+ start-index limit) total-count) (+ start-index limit) total-count))
    )
    (ok {
      total: total-count,
      start: start-index,
      end: end-index
    })
  )
)

;; title: skill-passport-core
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

