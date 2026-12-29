;;; my-copy-masked-tests.el --- Masked copy tests -*- lexical-binding: t; -*-

(require 'ert)
(require 'message)
(load (expand-file-name "../lisp/my-copy-masked.el" (file-name-directory load-file-name)))

(ert-deftest my-copy-masked-region ()
  (with-temp-buffer
    (let ((kill-ring nil)
          (kill-ring-yank-pointer nil)
          (interprogram-cut-function nil)
          (interprogram-paste-function nil)
          (transient-mark-mode t)
          (original "山田 太郎様\nfoo@example.org 090-1234-5678"))
      (should-error (my-copy-masked) :type 'user-error)
      (insert original)
      (push-mark (point-min) t t)
      (my-copy-masked)
      (should (equal (car kill-ring) "[NAME]様\n[EMAIL] [PHONE]"))
      (should (equal (buffer-string) original)))))

(ert-deftest my-copy-masked-draft ()
  (let ((text (concat "From: A <a@example.org>\nBcc: b@example.org\nSubject: secret\n"
                      mail-header-separator "\n090-1234-5678\n"
                      "<#part filename=\"abc.pdf\">\n<#/part>")))
    (should (equal (my-mask-message-draft text mail-header-separator nil)
                   (concat "From: [SENDER]\nBcc: [RECIPIENTS]\nSubject: [SUBJECT]\n\n"
                           "[PHONE]\n[ATTACHMENT]")))))

(ert-deftest my-copy-masked-incomplete-attachment ()
  (should-error (my-mask-message-attachments "<#part filename=\"abc.pdf\"")
                :type 'user-error))

(ert-deftest my-copy-masked-article ()
  (with-temp-buffer
    (insert "Subject: secret\n\nhttps://example.org/private\n"
            (propertize "hidden" 'invisible t)
            (propertize "abc.pdf" 'gnus-callback 'gnus-mm-display-part))
    (should (equal (my-mask-gnus-article (my-mask-gnus-visible-text))
                   "Subject: [SUBJECT]\n\n[URL]\n[ATTACHMENT]"))))
