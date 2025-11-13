;; Appointment Reminder Coordinator Contract
;; Automate appointment reminders, confirm attendance, track responses, reduce no-shows, and optimize schedule efficiency

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-APPOINTMENT-NOT-FOUND (err u101))
(define-constant ERR-INVALID-STATUS (err u102))
(define-constant ERR-ALREADY-CONFIRMED (err u103))
(define-constant ERR-ALREADY-CANCELLED (err u104))
(define-constant ERR-INVALID-DATE (err u105))
(define-constant ERR-INVALID-PATIENT (err u106))
(define-constant ERR-REMINDER-LIMIT-REACHED (err u107))
(define-constant ERR-CANNOT-MODIFY (err u108))

;; Status constants
(define-constant STATUS-SCHEDULED u1)
(define-constant STATUS-CONFIRMED u2)
(define-constant STATUS-CANCELLED u3)
(define-constant STATUS-NO-SHOW u4)
(define-constant STATUS-COMPLETED u5)
(define-constant STATUS-RESCHEDULED u6)

;; Reminder channel constants
(define-constant CHANNEL-SMS u1)
(define-constant CHANNEL-EMAIL u2)
(define-constant CHANNEL-BOTH u3)

;; Data Variables
(define-data-var appointment-counter uint u0)
(define-data-var reminder-counter uint u0)
(define-data-var total-appointments uint u0)
(define-data-var total-no-shows uint u0)
(define-data-var practice-admin principal CONTRACT-OWNER)

;; Data Maps
(define-map appointments
  { appointment-id: uint }
  {
    patient: principal,
    appointment-date: uint,
    appointment-time: uint,
    service-type: (string-ascii 100),
    status: uint,
    confirmed-at: (optional uint),
    reminder-channel: uint,
    reminder-schedule: uint,
    reminders-sent: uint,
    created-at: uint,
    updated-at: uint,
    notes: (string-utf8 500)
  }
)

(define-map patient-appointments
  { patient: principal, index: uint }
  { appointment-id: uint }
)

(define-map patient-appointment-count
  { patient: principal }
  { count: uint }
)

(define-map reminders
  { reminder-id: uint }
  {
    appointment-id: uint,
    channel: uint,
    sent-at: uint,
    response-received: bool,
    response-type: (optional uint)
  }
)

(define-map staff-members
  { staff: principal }
  { authorized: bool, role: (string-ascii 50) }
)

(define-map appointment-reminders
  { appointment-id: uint, reminder-index: uint }
  { reminder-id: uint }
)

;; Private Functions
(define-private (is-authorized (caller principal))
  (or 
    (is-eq caller (var-get practice-admin))
    (default-to false (get authorized (map-get? staff-members { staff: caller })))
  )
)

(define-private (is-patient-or-authorized (caller principal) (patient principal))
  (or (is-eq caller patient) (is-authorized caller))
)

(define-private (increment-counter)
  (let ((current (var-get appointment-counter)))
    (var-set appointment-counter (+ current u1))
    current
  )
)

(define-private (increment-reminder-counter)
  (let ((current (var-get reminder-counter)))
    (var-set reminder-counter (+ current u1))
    current
  )
)

;; Public Functions

;; Admin Functions
(define-public (set-practice-admin (new-admin principal))
  (begin
    (asserts! (is-eq tx-sender (var-get practice-admin)) ERR-NOT-AUTHORIZED)
    (var-set practice-admin new-admin)
    (ok true)
  )
)

(define-public (add-staff-member (staff principal) (role (string-ascii 50)))
  (begin
    (asserts! (is-eq tx-sender (var-get practice-admin)) ERR-NOT-AUTHORIZED)
    (ok (map-set staff-members { staff: staff } { authorized: true, role: role }))
  )
)

(define-public (remove-staff-member (staff principal))
  (begin
    (asserts! (is-eq tx-sender (var-get practice-admin)) ERR-NOT-AUTHORIZED)
    (ok (map-delete staff-members { staff: staff }))
  )
)

;; Appointment Management Functions
(define-public (create-appointment 
  (patient principal)
  (appointment-date uint)
  (appointment-time uint)
  (service-type (string-ascii 100))
  (reminder-channel uint)
  (reminder-schedule uint)
  (notes (string-utf8 500))
)
  (let
    (
      (appointment-id (increment-counter))
      (patient-count (default-to u0 (get count (map-get? patient-appointment-count { patient: patient }))))
    )
    (asserts! (is-authorized tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (> appointment-date block-height) ERR-INVALID-DATE)
    
    (map-set appointments
      { appointment-id: appointment-id }
      {
        patient: patient,
        appointment-date: appointment-date,
        appointment-time: appointment-time,
        service-type: service-type,
        status: STATUS-SCHEDULED,
        confirmed-at: none,
        reminder-channel: reminder-channel,
        reminder-schedule: reminder-schedule,
        reminders-sent: u0,
        created-at: block-height,
        updated-at: block-height,
        notes: notes
      }
    )
    
    (map-set patient-appointments
      { patient: patient, index: patient-count }
      { appointment-id: appointment-id }
    )
    
    (map-set patient-appointment-count
      { patient: patient }
      { count: (+ patient-count u1) }
    )
    
    (var-set total-appointments (+ (var-get total-appointments) u1))
    (ok appointment-id)
  )
)

(define-public (send-reminder (appointment-id uint) (channel uint))
  (let
    (
      (appointment (unwrap! (map-get? appointments { appointment-id: appointment-id }) ERR-APPOINTMENT-NOT-FOUND))
      (reminder-id (increment-reminder-counter))
      (current-reminders (get reminders-sent appointment))
    )
    (asserts! (is-authorized tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (or (is-eq (get status appointment) STATUS-SCHEDULED) 
                  (is-eq (get status appointment) STATUS-CONFIRMED)) ERR-INVALID-STATUS)
    (asserts! (< current-reminders u10) ERR-REMINDER-LIMIT-REACHED)
    
    (map-set reminders
      { reminder-id: reminder-id }
      {
        appointment-id: appointment-id,
        channel: channel,
        sent-at: block-height,
        response-received: false,
        response-type: none
      }
    )
    
    (map-set appointment-reminders
      { appointment-id: appointment-id, reminder-index: current-reminders }
      { reminder-id: reminder-id }
    )
    
    (map-set appointments
      { appointment-id: appointment-id }
      (merge appointment { reminders-sent: (+ current-reminders u1), updated-at: block-height })
    )
    
    (ok reminder-id)
  )
)

(define-public (confirm-appointment (appointment-id uint))
  (let
    (
      (appointment (unwrap! (map-get? appointments { appointment-id: appointment-id }) ERR-APPOINTMENT-NOT-FOUND))
    )
    (asserts! (is-patient-or-authorized tx-sender (get patient appointment)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status appointment) STATUS-SCHEDULED) ERR-ALREADY-CONFIRMED)
    
    (map-set appointments
      { appointment-id: appointment-id }
      (merge appointment { 
        status: STATUS-CONFIRMED, 
        confirmed-at: (some block-height),
        updated-at: block-height 
      })
    )
    (ok true)
  )
)

(define-public (cancel-appointment (appointment-id uint) (reason (string-utf8 500)))
  (let
    (
      (appointment (unwrap! (map-get? appointments { appointment-id: appointment-id }) ERR-APPOINTMENT-NOT-FOUND))
    )
    (asserts! (is-patient-or-authorized tx-sender (get patient appointment)) ERR-NOT-AUTHORIZED)
    (asserts! (or (is-eq (get status appointment) STATUS-SCHEDULED)
                  (is-eq (get status appointment) STATUS-CONFIRMED)) ERR-ALREADY-CANCELLED)
    
    (map-set appointments
      { appointment-id: appointment-id }
      (merge appointment { 
        status: STATUS-CANCELLED, 
        updated-at: block-height,
        notes: reason
      })
    )
    (ok true)
  )
)

(define-public (mark-no-show (appointment-id uint))
  (let
    (
      (appointment (unwrap! (map-get? appointments { appointment-id: appointment-id }) ERR-APPOINTMENT-NOT-FOUND))
    )
    (asserts! (is-authorized tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (or (is-eq (get status appointment) STATUS-SCHEDULED)
                  (is-eq (get status appointment) STATUS-CONFIRMED)) ERR-INVALID-STATUS)
    
    (map-set appointments
      { appointment-id: appointment-id }
      (merge appointment { status: STATUS-NO-SHOW, updated-at: block-height })
    )
    
    (var-set total-no-shows (+ (var-get total-no-shows) u1))
    (ok true)
  )
)

(define-public (mark-completed (appointment-id uint))
  (let
    (
      (appointment (unwrap! (map-get? appointments { appointment-id: appointment-id }) ERR-APPOINTMENT-NOT-FOUND))
    )
    (asserts! (is-authorized tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (or (is-eq (get status appointment) STATUS-SCHEDULED)
                  (is-eq (get status appointment) STATUS-CONFIRMED)) ERR-INVALID-STATUS)
    
    (map-set appointments
      { appointment-id: appointment-id }
      (merge appointment { status: STATUS-COMPLETED, updated-at: block-height })
    )
    (ok true)
  )
)

(define-public (reschedule-appointment 
  (appointment-id uint)
  (new-date uint)
  (new-time uint)
)
  (let
    (
      (appointment (unwrap! (map-get? appointments { appointment-id: appointment-id }) ERR-APPOINTMENT-NOT-FOUND))
    )
    (asserts! (is-patient-or-authorized tx-sender (get patient appointment)) ERR-NOT-AUTHORIZED)
    (asserts! (> new-date block-height) ERR-INVALID-DATE)
    (asserts! (not (is-eq (get status appointment) STATUS-CANCELLED)) ERR-CANNOT-MODIFY)
    (asserts! (not (is-eq (get status appointment) STATUS-COMPLETED)) ERR-CANNOT-MODIFY)
    
    (map-set appointments
      { appointment-id: appointment-id }
      (merge appointment { 
        appointment-date: new-date,
        appointment-time: new-time,
        status: STATUS-RESCHEDULED,
        updated-at: block-height 
      })
    )
    (ok true)
  )
)

;; Read-Only Functions
(define-read-only (get-appointment (appointment-id uint))
  (ok (map-get? appointments { appointment-id: appointment-id }))
)

(define-read-only (get-patient-appointments (patient principal) (index uint))
  (ok (map-get? patient-appointments { patient: patient, index: index }))
)

(define-read-only (get-patient-appointment-count (patient principal))
  (ok (default-to u0 (get count (map-get? patient-appointment-count { patient: patient }))))
)

(define-read-only (get-reminder (reminder-id uint))
  (ok (map-get? reminders { reminder-id: reminder-id }))
)

(define-read-only (get-appointment-reminder (appointment-id uint) (reminder-index uint))
  (ok (map-get? appointment-reminders { appointment-id: appointment-id, reminder-index: reminder-index }))
)

(define-read-only (get-no-show-rate)
  (let
    (
      (total (var-get total-appointments))
      (no-shows (var-get total-no-shows))
    )
    (if (is-eq total u0)
      (ok u0)
      (ok (/ (* no-shows u10000) total))
    )
  )
)

(define-read-only (get-total-appointments)
  (ok (var-get total-appointments))
)

(define-read-only (get-total-no-shows)
  (ok (var-get total-no-shows))
)

(define-read-only (is-staff-authorized (staff principal))
  (ok (default-to false (get authorized (map-get? staff-members { staff: staff }))))
)

(define-read-only (get-staff-role (staff principal))
  (ok (get role (map-get? staff-members { staff: staff })))
)

(define-read-only (get-practice-admin)
  (ok (var-get practice-admin))
)


;; title: appointment-reminder-coordinator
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

