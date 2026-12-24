;;; upascal-eglot.el --- Eglot integration for upascal-mode  -*- lexical-binding: t; -*-

;;; Commentary:

;; Register upascal-mode with Eglot using the Pascal language server
;; (pasls) and the "pascal" language identifier.

;;; Code:

(require 'cl-lib)
(require 'upascal-util)

(defvar eglot-server-programs)
(declare-function eglot-ensure "eglot" (&optional interactive))

(defcustom upascal-eglot-server-command nil
  "Command and arguments for the Pascal language server.
When nil, check the PASLS environment variable and `exec-path'.
Example: (\"pasls\" \"--stdio\")."
  :group 'upascal
  :type '(choice (const :tag "Auto" nil) (repeat string)))

(defun upascal--eglot-server-command ()
  "Return the Eglot server command, or nil when no server is found."
  (or upascal-eglot-server-command
      (let ((exe (upascal--pasls-program-name nil)))
        (when (and (stringp exe) (file-executable-p exe))
          (list exe)))))

(defun upascal-eglot-contact (_interactive _project)
  "Return the Eglot contact for Pascal buffers.
INTERACTIVE and PROJECT are ignored."
  (or (upascal--eglot-server-command)
      (user-error
       "Pascal language server not found; install pasls or set `upascal-eglot-server-command'")))

(defun upascal-eglot-install ()
  "Register `upascal-mode' in `eglot-server-programs'."
  (interactive)
  (require 'eglot)
  (let ((key '(upascal-mode :language-id "pascal")))
    (setq eglot-server-programs
          (cons (cons key 'upascal-eglot-contact)
                (cl-remove-if
                 (lambda (entry)
                   (and (listp (car entry))
                        (equal (car entry) key)))
                 eglot-server-programs)))))

;;;###autoload
(defun upascal-eglot-ensure ()
  "Start Eglot for the current Pascal buffer."
  (interactive)
  (unless (upascal--eglot-server-command)
    (user-error
     "Pascal language server not found; install pasls or set `upascal-eglot-server-command'"))
  (upascal-eglot-install)
  (eglot-ensure))

(put 'upascal-mode 'eglot-language-id "pascal")

(when (featurep 'eglot)
  (upascal-eglot-install))
(with-eval-after-load 'eglot
  (upascal-eglot-install))

(provide 'upascal-eglot)

;;; upascal-eglot.el ends here
