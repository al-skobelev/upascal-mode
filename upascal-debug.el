;;; upascal-debug.el --- Debugging support for upascal-mode  -*- lexical-binding: t; -*-

;;; Commentary:

;; Compile with debug information and start a debugger.  Dape is used
;; when an lldb-dap or a DAP-capable gdb is available; GDB MI and
;; realgud-lldb are used as fallbacks.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'upascal-util)
(require 'upascal-compile)

(declare-function dape "dape" (&optional config skip-compile))
(declare-function realgud--lldb "realgud-lldb" (&optional opt-cmd-line no-reset))

(defcustom upascal-debugger-backend 'auto
  "Debugger backend used by `upascal-debug'.
`auto' prefers Dape with lldb-dap or a DAP-capable GDB, then GDB MI,
then realgud-lldb."
  :group 'upascal
  :type '(choice (const auto) (const dape) (const gdb) (const gud)
                 (const realgud-lldb)))

(defcustom upascal-debug-adapter 'auto
  "Debug adapter used with Dape.
Possible values are `auto', `lldb-dap' and `gdb'."
  :group 'upascal
  :type '(choice (const auto) (const lldb-dap) (const gdb)))

(defcustom upascal-lldb-dap-program nil
  "Path to lldb-dap.
When nil, check the LLDB_DAP environment variable, `exec-path', and the
macOS developer toolchain."
  :group 'upascal
  :type '(choice (const :tag "Auto" nil) file))

(defcustom upascal-gdb-program nil
  "Path to GDB.
When nil, check the GDB environment variable and then `gdb' in
`exec-path'."
  :group 'upascal
  :type '(choice (const :tag "Auto" nil) file))

(defcustom upascal-debug-args nil
  "Default arguments passed to the debugged program."
  :group 'upascal
  :type '(repeat string))

(defcustom upascal-debug-stop-on-entry nil
  "When non-nil, ask the debugger to stop at program entry."
  :group 'upascal
  :type 'boolean
  :safe #'booleanp)

(defun upascal--gdb-executable ()
  "Return the GDB executable, or nil."
  (let ((exe (or (upascal--usable-program upascal-gdb-program)
                 (and (upascal--env-value "GDB")
                      (upascal--usable-program (upascal--env-value "GDB")))
                 (upascal--usable-program "gdb"))))
    (and (stringp exe) (file-executable-p exe) exe)))

(defun upascal--gdb-supports-dap-p (gdb)
  "Return non-nil when GDB supports the DAP interpreter."
  (when gdb
    (with-temp-buffer
      (ignore-errors
        (call-process gdb nil t nil "--version"))
      (goto-char (point-min))
      (when (re-search-forward
             "GNU gdb \\(?:([^)]+)[ \t]+\\)?\\([0-9]+\\)" nil t)
        (>= (string-to-number (match-string 1)) 14)))))

(defun upascal--dape-available-p ()
  "Return non-nil when Dape can be loaded."
  (or (fboundp 'dape)
      (and (require 'dape nil t) t)))

(defun upascal--dape-config (adapter executable directory args)
  "Build a Dape configuration plist.
ADAPTER is `lldb-dap' or `gdb', EXECUTABLE is the program to debug,
DIRECTORY is its working directory and ARGS are program arguments."
  (pcase adapter
    ('lldb-dap
     (list 'command (upascal--lldb-dap-program-name
                     upascal-lldb-dap-program)
           'modes '(upascal-mode)
           :type "lldb-dap"
           :request "launch"
           :cwd directory
           :program executable
           :args (vconcat args)
           :stopOnEntry upascal-debug-stop-on-entry))
    ('gdb
     (list 'command (upascal--gdb-executable)
           'command-args (list "--interpreter=dap")
           'modes '(upascal-mode)
           :type "gdb"
           :request "launch"
           :cwd directory
           :program executable
           :args (vconcat args)
           :stopAtBeginningOfMainSubprogram upascal-debug-stop-on-entry))
    (_ (user-error "Unknown Dape adapter: %s" adapter))))

(defun upascal--start-dape (executable directory args)
  "Start Dape debugging EXECUTABLE in DIRECTORY with ARGS."
  (unless (upascal--dape-available-p)
    (user-error "Dape is not installed; use `upascal-debugger-backend' `gdb'"))
  (let* ((preference upascal-debug-adapter)
         (lldb-dap (upascal--lldb-dap-program-name upascal-lldb-dap-program))
         (gdb (upascal--gdb-executable))
         (adapter
          (pcase preference
            ('lldb-dap 'lldb-dap)
            ('gdb 'gdb)
            (_ (cond
                ((and (stringp lldb-dap) (file-executable-p lldb-dap))
                 'lldb-dap)
                ((and gdb (upascal--gdb-supports-dap-p gdb)) 'gdb)
                (t (user-error
                    "No DAP adapter found; set `upascal-lldb-dap-program' or use GDB")))))))
    (when (and (eq adapter 'lldb-dap)
               (not (and (stringp lldb-dap) (file-executable-p lldb-dap))))
      (user-error "lldb-dap not found; set `upascal-lldb-dap-program'"))
    (when (and (eq adapter 'gdb)
               (not (and gdb (file-executable-p gdb))))
      (user-error "GDB not found; set `upascal-gdb-program'"))
    (dape (upascal--dape-config adapter executable directory args))))

(defun upascal--gdb-command-line (executable args)
  "Build a GDB command line for EXECUTABLE with ARGS."
  (concat (mapconcat #'shell-quote-argument (list (upascal--gdb-executable)
                                                 "--args"
                                                 executable)
                     " ")
          (when args
            (concat " "
                    (mapconcat #'shell-quote-argument args " ")))))

(defun upascal--start-gdb (executable directory args)
  "Start GDB MI debugging EXECUTABLE in DIRECTORY with ARGS."
  (let* ((gdb (upascal--gdb-executable))
         (default-directory directory))
    (unless gdb
      (user-error "GDB not found; set `upascal-gdb-program'"))
    (require 'gdb nil t)
    (if (fboundp 'gdb)
        (gdb (format "gdb -i=mi --args %s%s"
                     (shell-quote-argument executable)
                     (if args
                         (concat " "
                                 (mapconcat #'shell-quote-argument args " "))
                       "")))
      (require 'gud)
      (gud-gdb (upascal--gdb-command-line executable args)))))

(defun upascal--start-realgud-lldb (executable directory args)
  "Start realgud-lldb debugging EXECUTABLE in DIRECTORY with ARGS."
  (let ((default-directory directory))
    (unless (require 'realgud-lldb nil t)
      (user-error "realgud-lldb is not installed"))
    (let ((cmd (concat (mapconcat #'shell-quote-argument
                                  (list "lldb" executable)
                                  " ")
                       (when args
                         (concat " "
                                 (mapconcat #'shell-quote-argument args " "))))))
      (realgud--lldb cmd))))

(defun upascal--debug-backend ()
  "Return the debugger backend symbol chosen for this session."
  (if (not (eq upascal-debugger-backend 'auto))
      upascal-debugger-backend
    (let ((lldb-dap (upascal--lldb-dap-program-name
                     upascal-lldb-dap-program))
          (gdb (upascal--gdb-executable)))
      (cond
       ((and (upascal--dape-available-p)
             (stringp lldb-dap)
             (file-executable-p lldb-dap))
        'dape)
       ((and (upascal--dape-available-p)
             gdb
             (upascal--gdb-supports-dap-p gdb))
        'dape)
       (gdb 'gdb)
       ((and (upascal-find-program "lldb")
             (require 'realgud-lldb nil t))
        'realgud-lldb)
       (t (user-error
           "No debugger found; install dape/lldb-dap or GDB"))))))

;;;###autoload
(defun upascal-debug (&optional arg)
  "Compile the program with debug information and start debugging.
With prefix argument ARG, prompt for program arguments."
  (interactive "P")
  (when (and (buffer-file-name) (buffer-modified-p))
    (save-buffer))
  (let* ((source (upascal--main-source-file t))
         (args (if arg
                   (split-string-and-unquote
                    (read-string "Program arguments: "))
                 upascal-debug-args))
         (options (append upascal-compile-options
                          upascal-debug-compile-options))
         (result (upascal--compile-source-sync source options))
         (output (cdr result)))
    (unless (eq (car result) 0)
      (upascal--show-compile-output output)
      (user-error "Debug compilation failed"))
    (let ((executable (upascal--executable-path-for-file source))
          (directory (file-name-directory source)))
      (unless (file-executable-p executable)
        (user-error "Executable not found: %s" executable))
      (pcase (upascal--debug-backend)
        ('dape (upascal--start-dape executable directory args))
        ('gdb (upascal--start-gdb executable directory args))
        ('gud (progn
                (require 'gud)
                (let ((default-directory directory))
                  (gud-gdb (upascal--gdb-command-line executable args)))))
        ('realgud-lldb
         (upascal--start-realgud-lldb executable directory args))
        (backend (user-error "Unknown debugger backend: %s" backend))))))

(provide 'upascal-debug)

;;; upascal-debug.el ends here
