;;; upascal-check.el --- Syntax checking for upascal-mode  -*- lexical-binding: t; -*-

;;; Commentary:

;; Flymake backend, optional Flycheck checker and a compilation-mode
;; syntax check command for Free Pascal sources.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'flymake)
(require 'upascal-util)
(require 'upascal-compile)

(defvar flycheck-checkers)
(declare-function flycheck-define-generic-checker "flycheck")
(declare-function flycheck-verification-result-new "flycheck")
(declare-function flycheck-error-new-at "flycheck")

(defcustom upascal-check-options '("-s" "-vwn")
  "Options passed to FPC for syntax and semantic checking.
`-s' stops before the assembler and linker stage."
  :group 'upascal
  :type '(repeat string))

(defcustom upascal-check-directory nil
  "Directory for intermediate files produced by syntax checking.
When nil, a per-project directory inside `temporary-file-directory'
is used."
  :group 'upascal
  :type '(choice (const :tag "Temporary directory" nil) directory))

(defcustom upascal-flymake-when-eglot nil
  "When non-nil, keep the FPC Flymake backend active under Eglot."
  :group 'upascal
  :type 'boolean
  :safe #'booleanp)

(defvar-local upascal--flymake-process nil
  "Current Flymake FPC process in this buffer.")

(defun upascal--check-output-directory (source)
  "Return the output directory for checking SOURCE."
  (let ((dir
         (if upascal-check-directory
             (expand-file-name upascal-check-directory
                               (file-name-directory source))
           (expand-file-name
            (format "upascal-check-%s"
                    (substring (md5 (file-name-directory source)) 0 12))
            temporary-file-directory))))
    (make-directory dir t)
    dir))

(defun upascal--check-command-args (source)
  "Return FPC argument list for checking SOURCE."
  (append upascal-fpc-options
          upascal-check-options
          (upascal--fpc-output-args (upascal--check-output-directory source))
          (list source)))

(defun upascal--parse-fpc-output (output)
  "Parse FPC OUTPUT and return a list of message plists.
Each plist has :file, :line, :col, :severity and :message."
  (let (result)
    (dolist (line (split-string output "\r?\n" t))
      (when (string-match
             "^\\([^(\r\n]+\\)(\\([0-9]+\\)\\(?:,\\([0-9]+\\)\\)?) \\(Fatal\\|Error\\|Warning\\|Hint\\|Note\\): \\(.*\\)$"
             line)
        (push (list :file (match-string 1 line)
                    :line (string-to-number (match-string 2 line))
                    :col (and (match-string 3 line)
                              (string-to-number (match-string 3 line)))
                    :severity (match-string 4 line)
                    :message (match-string 5 line))
              result)))
    (nreverse result)))

(defun upascal--same-file-p (file1 file2)
  "Return non-nil when FILE1 and FILE2 refer to the same file."
  (let ((a (condition-case nil (file-truename (expand-file-name file1))
               (error (expand-file-name file1))))
        (b (condition-case nil (file-truename (expand-file-name file2))
               (error (expand-file-name file2)))))
    (equal a b)))

(defun upascal--diagnostic-region (line col)
  "Return a (BEG . END) region for LINE and COL in the current buffer."
  (save-excursion
    (goto-char (point-min))
    (forward-line (1- line))
    (let* ((line-beg (line-beginning-position))
           (line-end (line-end-position))
           (beg (min line-end (+ line-beg (max 0 (1- col)))))
           (end (min line-end (max (1+ beg) (+ beg 1)))))
      (when (= beg end)
        (if (> beg line-beg)
            (setq beg (1- beg))
          (setq end (min (point-max) (1+ end)))))
      (cons beg (max beg end)))))

(defun upascal--diagnostics-for-buffer (buffer source output)
  "Return Flymake diagnostics for BUFFER, SOURCE and compiler OUTPUT."
  (let ((source-dir (file-name-directory source))
        (diagnostics nil))
    (with-current-buffer buffer
      (dolist (item (upascal--parse-fpc-output output))
        (let ((file (expand-file-name (plist-get item :file) source-dir)))
          (when (upascal--same-file-p file source)
            (let* ((line (max 1 (plist-get item :line)))
                   (col (max 1 (or (plist-get item :col) 1)))
                   (severity (pcase (plist-get item :severity)
                               ((or "Fatal" "Error") :error)
                               ("Warning" :warning)
                               (_ :note)))
                   (text (format "%s: %s"
                                 (plist-get item :severity)
                                 (plist-get item :message)))
                   (region (upascal--diagnostic-region line col)))
              (push (flymake-make-diagnostic
                     buffer (car region) (cdr region) severity text)
                    diagnostics))))))
    (nreverse diagnostics)))

(defun upascal--flymake-sentinel (proc _event)
  "Handle completion of Flymake process PROC."
  (when (memq (process-status proc) '(exit signal closed failed))
    (let* ((buffer (process-get proc 'upascal-buffer))
           (source (process-get proc 'upascal-source))
           (report-fn (process-get proc 'upascal-report))
           (outbuf (process-buffer proc))
           (output (if (and outbuf (buffer-live-p outbuf))
                       (with-current-buffer outbuf (buffer-string))
                     "")))
      (when (and outbuf (buffer-live-p outbuf))
        (kill-buffer outbuf))
      (when (buffer-live-p buffer)
        (with-current-buffer buffer
          (when (eq proc upascal--flymake-process)
            (setq upascal--flymake-process nil)
            (when report-fn
              (funcall report-fn
                       (upascal--diagnostics-for-buffer
                        buffer source output)))))))))

(defun upascal-flymake-backend (report-fn &rest _args)
  "Flymake backend checking the current buffer with FPC.
REPORT-FN receives the resulting diagnostics."
  (cond
   ((and (not upascal-flymake-when-eglot)
         (fboundp 'eglot-managed-p)
         (eglot-managed-p))
    (setq upascal--flymake-process nil)
    (funcall report-fn nil)
    nil)
   ((null (buffer-file-name))
    (setq upascal--flymake-process nil)
    (funcall report-fn nil)
    nil)
   (t
    (let* ((source (buffer-file-name))
           (exe (upascal--fpc-program-name upascal-fpc-program))
           (default-directory (file-name-directory source)))
      (when (process-live-p upascal--flymake-process)
        (kill-process upascal--flymake-process))
      (if (not (and (stringp exe) (file-executable-p exe)))
          (let ((beg (point-min))
                (end (min (point-max) (1+ (point-min)))))
            (setq upascal--flymake-process nil)
            (funcall report-fn
                     (list (flymake-make-diagnostic
                            (current-buffer) beg end :error
                            "FPC not found; set `upascal-fpc-program'"))))
        (let* ((outbuf (generate-new-buffer " *upascal-flymake*"))
               (args (upascal--check-command-args source))
               (proc (make-process
                      :name "upascal-flymake"
                      :buffer outbuf
                      :command (cons exe args)
                      :connection-type 'pipe
                      :noquery t
                      :sentinel #'upascal--flymake-sentinel)))
          (process-put proc 'upascal-buffer (current-buffer))
          (process-put proc 'upascal-source source)
          (process-put proc 'upascal-report report-fn)
          (setq upascal--flymake-process proc)
          proc))))))

(defun upascal-flymake-setup ()
  "Enable Flymake with the FPC backend in the current buffer."
  (unless (derived-mode-p 'upascal-mode)
    (user-error "Not in an upascal-mode buffer"))
  (unless (memq #'upascal-flymake-backend flymake-diagnostic-functions)
    (add-hook 'flymake-diagnostic-functions
              #'upascal-flymake-backend nil t))
  (flymake-mode 1))

;;;###autoload
(defun upascal-check-syntax ()
  "Check the current file with FPC and show the results."
  (interactive)
  (let* ((source (or (buffer-file-name) (user-error "Buffer has no file")))
         (exe (upascal--fpc-executable))
         (args (upascal--check-command-args source))
         (command (mapconcat #'shell-quote-argument (cons exe args) " ")))
    (upascal--start-compilation command (file-name-directory source)
                                "*upascal-check*")))

(defun upascal-clean-check-cache ()
  "Remove cached syntax check directories from `temporary-file-directory'."
  (interactive)
  (dolist (dir (file-expand-wildcards
                (expand-file-name "upascal-check-*" temporary-file-directory)))
    (delete-directory dir t)))

;;; Optional Flycheck support

(defun upascal--flycheck-level (severity)
  "Return Flycheck level for FPC SEVERITY."
  (pcase severity
    ((or "Fatal" "Error") 'error)
    ("Warning" 'warning)
    (_ 'info)))

(defun upascal--flycheck-errors (buffer source output checker)
  "Return Flycheck errors from OUTPUT for BUFFER and SOURCE."
  (let ((source-dir (file-name-directory source))
        (errors nil))
    (dolist (item (upascal--parse-fpc-output output))
      (let ((file (expand-file-name (plist-get item :file) source-dir)))
        (when (upascal--same-file-p file source)
          (push (flycheck-error-new-at
                 (max 1 (plist-get item :line))
                 (or (plist-get item :col) 1)
                 (upascal--flycheck-level (plist-get item :severity))
                 (plist-get item :message)
                 :checker checker
                 :buffer buffer
                 :filename source)
                errors))))
    (nreverse errors)))

(defun upascal--flycheck-sentinel (proc _event)
  "Handle completion of Flycheck process PROC."
  (when (memq (process-status proc) '(exit signal closed failed))
    (let* ((buffer (process-get proc 'upascal-buffer))
           (source (process-get proc 'upascal-source))
           (checker (process-get proc 'upascal-checker))
           (callback (process-get proc 'upascal-callback))
           (outbuf (process-buffer proc))
           (output (if (and outbuf (buffer-live-p outbuf))
                       (with-current-buffer outbuf (buffer-string))
                     "")))
      (when (and outbuf (buffer-live-p outbuf))
        (kill-buffer outbuf))
      (when (buffer-live-p buffer)
        (with-current-buffer buffer
          (funcall callback
                   'finished
                   (upascal--flycheck-errors buffer source output checker)))))))

(defun upascal-flycheck-start (checker callback)
  "Start Flycheck CHECKER and report results through CALLBACK."
  (let* ((buffer (current-buffer))
         (source (or (buffer-file-name) (user-error "Buffer has no file")))
         (exe (upascal--fpc-program-name upascal-fpc-program)))
    (if (not (and (stringp exe) (file-executable-p exe)))
        (progn
          (funcall callback 'errored
                   "FPC not found; set `upascal-fpc-program'")
          nil)
      (let* ((outbuf (generate-new-buffer " *upascal-flycheck*"))
             (args (upascal--check-command-args source))
             (default-directory (file-name-directory source))
             (proc (make-process
                    :name "upascal-flycheck"
                    :buffer outbuf
                    :command (cons exe args)
                    :connection-type 'pipe
                    :noquery t
                    :sentinel #'upascal--flycheck-sentinel)))
        (process-put proc 'upascal-buffer buffer)
        (process-put proc 'upascal-source source)
        (process-put proc 'upascal-checker checker)
        (process-put proc 'upascal-callback callback)
        proc))))

(defun upascal-flycheck-interrupt (_checker context)
  "Interrupt Flycheck process CONTEXT."
  (when (process-live-p context)
    (kill-process context)))

(defun upascal-flycheck-verify (_checker)
  "Return Flycheck verification results for the FPC checker."
  (let ((exe (upascal--fpc-program-name upascal-fpc-program)))
    (list (flycheck-verification-result-new
           :label "FPC"
           :message (if (and (stringp exe) (file-executable-p exe))
                        exe
                      "not found")
           :face (if (and (stringp exe) (file-executable-p exe))
                     'success 'error)))))

(with-eval-after-load 'flycheck
  (flycheck-define-generic-checker 'upascal-fpc
    "Check Pascal source with the Free Pascal compiler."
    :start #'upascal-flycheck-start
    :interrupt #'upascal-flycheck-interrupt
    :modes '(upascal-mode)
    :verify #'upascal-flycheck-verify)
  (add-to-list 'flycheck-checkers 'upascal-fpc))

(provide 'upascal-check)

;;; upascal-check.el ends here
