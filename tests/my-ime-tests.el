;;; my-ime-tests.el --- Tests for shared IME state handling -*- lexical-binding: t; -*-

(require 'ert)
(require 'cl-lib)

(defvar repeat-in-progress)
(defvar isearch-mode)

;; Load only definitions from the minibuffer declaration.  This avoids
;; initializing packages, installing global hooks, or contacting a desktop IME.
(let* ((root (file-name-directory (directory-file-name
                                   (file-name-directory (or load-file-name buffer-file-name)))))
       (file (expand-file-name "init.el" root))
       declaration)
  (with-temp-buffer
    (insert-file-contents file)
    (goto-char (point-min))
    (condition-case nil
        (while t
          (let ((form (read (current-buffer))))
            (when (and (eq (car-safe form) 'use-package)
                       (eq (cadr form) 'minibuffer))
              (setq declaration form))))
      (end-of-file nil)))
  (unless declaration (error "Could not find minibuffer declaration"))
  (dolist (form (cdr (memq :config declaration)))
    (when (memq (car-safe form) '(defvar defvar-local defun))
      (eval form t))))

(defmacro my-ime-test-with-backend (&rest body)
  "Run BODY with an in-memory IME and fresh shared state."
  (declare (indent 0) (debug t))
  `(let ((my-ime-prefix-state nil)
         (my-ime-editing-buffer (current-buffer))
         (repeat-in-progress nil)
         (ime-status t)
         (ime-writes nil))
     (cl-letf (((symbol-function 'my-ime-available-p) (lambda () t))
               ((symbol-function 'my-ime-open-p) (lambda () ime-status))
               ((symbol-function 'my-ime-set-status)
                (lambda (status) (push status ime-writes) (setq ime-status status))))
       (save-window-excursion
         (with-temp-buffer
           (switch-to-buffer (current-buffer))
           (setq my-ime-editing-buffer (current-buffer))
           ,@body)))))

(ert-deftest my-ime-prefix-restores-on-and-off ()
  (dolist (initial '(t nil))
    (my-ime-test-with-backend
      (setq ime-status initial)
      (let ((translate (my-ime-prefix-translation [24])))
        (should (equal (funcall translate) [24]))
        (should-not ime-status)
        (should (consp my-ime-prefix-state))
        (my-ime-after-command)
        (should (eq ime-status initial))
        (should-not my-ime-prefix-state)
        (should (eq my-ime-editing-status initial))))))

(ert-deftest my-ime-prefix-minibuffer-handoff-and-cancel ()
  (my-ime-test-with-backend
    (with-temp-buffer
      (funcall (my-ime-prefix-translation [24]))
      (with-temp-buffer
        (cl-letf (((symbol-function 'minibufferp) (lambda (&rest _) t)))
          (my-minibuffer-disable-ime)
          (should-not my-ime-prefix-state)
          (should (equal my-minibuffer-ime-open-status '(t . t)))
          ;; A prefix begun in the minibuffer must be discarded on exit,
          ;; including the exit path used for a cancelled minibuffer.
          (funcall (my-ime-prefix-translation [24]))
          (my-minibuffer-restore-ime)
          (should ime-status)
          (should-not my-ime-prefix-state)
          (should-not my-minibuffer-ime-open-status))))))

(ert-deftest my-ime-recursive-minibuffers-save-independently ()
  (my-ime-test-with-backend
    (with-temp-buffer
      (my-minibuffer-disable-ime)
      (should-not ime-status)
      (with-temp-buffer
        (my-minibuffer-disable-ime)
        (setq ime-status t)
        (my-minibuffer-restore-ime)
        (should-not ime-status))
      (should (equal my-minibuffer-ime-open-status '(t . t)))
      (my-minibuffer-restore-ime)
      (should ime-status))))

(ert-deftest my-ime-readonly-search-and-editable-restore ()
  (my-ime-test-with-backend
    (my-ime-before-command)
    (setq buffer-read-only t)
    (my-ime-after-command)
    (should-not ime-status)
    (should my-ime-editing-status)
    ;; The user can enable the IME during search; ending it turns it off.
    (setq ime-status t)
    (my-ime-after-isearch)
    (should-not ime-status)
    (setq buffer-read-only nil)
    (my-ime-before-command)
    (my-ime-after-command)
    (should ime-status)
    (should (eq my-ime-editing-buffer (current-buffer)))))

(ert-deftest my-ime-repeat-restores-after-exit ()
  (my-ime-test-with-backend
    (my-ime-before-command)
    (setq repeat-in-progress t)
    (my-ime-after-command)
    (should-not ime-status)
    (should-not my-ime-editing-buffer)
    (setq repeat-in-progress nil)
    (my-ime-after-repeat-exit)
    (should ime-status)
    (should-not my-ime-prefix-state)))

(ert-deftest my-ime-readonly-to-repeat-restores-after-exit ()
  (my-ime-test-with-backend
    (my-ime-before-command)
    (setq buffer-read-only t)
    (my-ime-after-command)
    (setq buffer-read-only nil repeat-in-progress t)
    (my-ime-before-command)
    (my-ime-after-command)
    (should-not ime-status)
    (should-not my-ime-editing-buffer)
    (should my-ime-editing-status)
    (setq repeat-in-progress nil)
    (my-ime-after-repeat-exit)
    (should ime-status)))

(ert-deftest my-ime-unavailable-does-not-change-backend ()
  (my-ime-test-with-backend
    (cl-letf (((symbol-function 'my-ime-available-p) (lambda () nil)))
      (with-temp-buffer
        (funcall (my-ime-prefix-translation [24]))
        (my-ime-before-command)
        (my-ime-after-command)
        (my-minibuffer-disable-ime)
        (my-minibuffer-restore-ime)
        (setq buffer-read-only t)
        (my-ime-after-isearch)
        (should ime-status)
        (should-not ime-writes)
        (should-not my-ime-prefix-state)
        (should-not my-ime-editing-status)))))

(ert-deftest my-ime-switch-buffers-and-search ()
  (my-ime-test-with-backend
    (let ((first (current-buffer)))
      (my-ime-before-command)
      (with-temp-buffer
        (switch-to-buffer (current-buffer))
        (my-ime-after-command)
        (should-not ime-status)
        (let ((isearch-mode t))
          (setq ime-status t)
          (my-ime-before-command)
          (my-ime-after-command)
          (should ime-status))
        (my-ime-after-isearch)
        (should-not ime-status)
        (switch-to-buffer first)
        (my-ime-after-command)
        (should ime-status)))))

(ert-deftest my-ime-temporary-command-map ()
  (my-ime-test-with-backend
    (my-ime-before-command)
    (let ((overriding-local-map (make-sparse-keymap)))
      (my-ime-after-command)
      (should-not ime-status))
    (my-ime-after-command)
    (should ime-status)))

(ert-deftest my-ime-pgtk-dispatch ()
  (let ((window-system 'pgtk) state calls)
    (cl-letf (((symbol-function 'terminal-parameter) (lambda (_ _) state))
              ((symbol-function 'set-terminal-parameter)
               (lambda (_ _ value) (setq state value)))
              ((symbol-function 'pgtk-use-im-context)
               (lambda (status) (push status calls))))
      (should (my-ime-available-p))
      (my-ime-set-status t)
      (should (my-ime-open-p))
      (my-ime-set-status t)
      (my-ime-set-status nil)
      (should-not (my-ime-open-p))
      (should (equal calls '(nil t))))))

(ert-deftest my-ime-windows-dispatch ()
  (let ((window-system 'w32) written)
    (cl-letf (((symbol-function 'w32-get-ime-open-status) (lambda () written))
              ((symbol-function 'w32-set-ime-open-status) (lambda (status) (setq written status)))
              ((symbol-function 'my-ime-update-indicator) #'ignore))
      (should (my-ime-available-p))
      (my-ime-set-status t)
      (should (my-ime-open-p))
      (my-ime-set-status nil)
      (should-not (my-ime-open-p)))))

;;; my-ime-tests.el ends here
