;;; upascal-util.el --- Shared helpers for upascal-mode  -*- lexical-binding: t; -*-

;;; Commentary:

;; Executable lookup and small helpers shared by the upascal modules.
;; Tool locations are resolved from customization variables, environment
;; variables, the executable search path, and the layout around the
;; detected FPC binary.

;;; Code:

(require 'cl-lib)
(require 'subr-x)

(defgroup upascal nil
  "Editing support for Free Pascal and Delphi."
  :group 'languages
  :prefix "upascal-")

(defun upascal--env-value (name)
  "Return the non-empty value of environment variable NAME, or nil."
  (let ((value (getenv name)))
    (and value (not (string-empty-p value)) value)))

(defun upascal--usable-program (program)
  "Return an executable path for PROGRAM, or nil.
PROGRAM may be a path or a command name searched in `exec-path'."
  (when (and (stringp program) (not (string-empty-p program)))
    (let ((full (if (string-match-p "[/\\]" program)
                    (expand-file-name program)
                  (executable-find program))))
      (and full (file-executable-p full) full))))

(defun upascal--first-executable (paths)
  "Return the first existing executable file in PATHS."
  (cl-loop for path in paths
           for full = (and path (upascal--usable-program path))
           when full return full))

(defun upascal-find-program (program &optional extra-paths)
  "Find PROGRAM, checking EXTRA-PATHS when PROGRAM is not found.
PROGRAM may be an absolute path, a path starting with ~, a command name,
or nil.  Return the absolute executable name, or PROGRAM unchanged when
no existing executable is found."
  (cond
   ((and program (upascal--usable-program program))
    (upascal--usable-program program))
   ((upascal--first-executable extra-paths))
   (t program)))

(defun upascal--fpc-fallback ()
  "Return the default FPC executable.
Prefer an `fpc.sh' wrapper next to `fpc', since fpcup-style
installations use it to load the matching `fpc.cfg'."
  (let ((fpc (executable-find "fpc")))
    (cond
     ((and fpc
           (let ((wrapper (expand-file-name "fpc.sh"
                                            (file-name-directory fpc))))
             (and (file-executable-p wrapper) wrapper))))
     (fpc)
     ((executable-find "fpc.sh"))
     (t "fpc"))))

(defun upascal--fpc-program-name (configured)
  "Return the FPC executable according to CONFIGURED or auto-detection.
If CONFIGURED is nil, check the FPC environment variable, then `fpc'
and `fpc.sh' in `exec-path'."
  (or (upascal--usable-program configured)
      (let ((env (upascal--env-value "FPC")))
        (and env (upascal--usable-program env)))
      (upascal--usable-program (upascal--fpc-fallback))
      (or configured "fpc")))

(defun upascal--detected-fpc-path ()
  "Return the detected FPC executable path, or nil."
  (upascal--fpc-program-name nil))

(defun upascal--fpc-layout-paths (name)
  "Return paths for NAME relative to the detected FPC installation layout."
  (when-let* ((fpc (upascal--detected-fpc-path))
              (bin-dir (file-name-directory fpc))
              (parent1 (file-name-directory (directory-file-name bin-dir)))
              (parent2 (file-name-directory (directory-file-name parent1)))
              (parent3 (file-name-directory (directory-file-name parent2))))
    (list (expand-file-name name bin-dir)
          (expand-file-name name parent1)
          (expand-file-name name parent2)
          (expand-file-name name parent3))))

(defun upascal--tool-program-name (configured env-name names extra-paths)
  "Resolve an executable from several sources.
CONFIGURED wins when it names an executable.  Otherwise try ENV-NAME,
EXTRA-PATHS, and then NAMES on `exec-path'."
  (or (upascal--usable-program configured)
      (let ((env (upascal--env-value env-name)))
        (and env (upascal--usable-program env)))
      (upascal--first-executable extra-paths)
      (cl-loop for name in names
               for exe = (upascal--usable-program name)
               when exe return exe)
      (or configured (car names))))

(defun upascal--lazbuild-program-name (configured)
  "Return the lazbuild executable according to CONFIGURED or auto-detection.
Auto-detection checks the LAZBUILD environment variable, layouts around
the detected FPC installation, and `exec-path'."
  (upascal--tool-program-name
   configured "LAZBUILD" '("lazbuild")
   (append
    (when-let* ((fpc (upascal--detected-fpc-path)))
      (let* ((bin-dir (file-name-directory fpc))
             (parent1 (file-name-directory (directory-file-name bin-dir)))
             (parent2 (file-name-directory (directory-file-name parent1)))
             (parent3 (file-name-directory (directory-file-name parent2))))
        (append
         (list (expand-file-name "lazbuild" bin-dir)
               (expand-file-name "lazbuild" parent1)
               (expand-file-name "lazbuild" parent2)
               (expand-file-name "lazarus/lazbuild" parent3)
               (expand-file-name "lazbuild" parent3))
         (file-expand-wildcards
          (expand-file-name "lazarus*/lazbuild" parent3)))))
    (upascal--fpc-layout-paths "lazbuild"))))

(defun upascal--ptop-program-name (configured)
  "Return the ptop executable according to CONFIGURED or auto-detection.
Auto-detection checks the PTOP environment variable, the directory of
the detected FPC binary, and `exec-path'."
  (upascal--tool-program-name
   configured "PTOP" '("ptop")
   (append (upascal--fpc-layout-paths "ptop")
           (upascal--fpc-layout-paths "ptop.exe"))))

(defun upascal--pasls-program-name (configured)
  "Return the Pascal language server according to CONFIGURED or auto-detection.
Auto-detection checks the PASLS environment variable and `exec-path'."
  (upascal--tool-program-name
   configured "PASLS"
   '("pasls" "pascal-language-server" "ppls")
   nil))

(defun upascal--lldb-dap-platform-paths ()
  "Return platform-specific lldb-dap locations, if any."
  (if (eq system-type 'darwin)
      (append (when-let* ((developer (upascal--env-value "DEVELOPER_DIR")))
                (list (expand-file-name "usr/bin/lldb-dap" developer)))
              '("/Applications/Xcode.app/Contents/Developer/usr/bin/lldb-dap"
                "/Library/Developer/CommandLineTools/usr/bin/lldb-dap"))
    nil))

(defun upascal--lldb-dap-program-name (configured)
  "Return lldb-dap according to CONFIGURED or auto-detection.
Auto-detection checks the LLDB_DAP environment variable, `exec-path',
and the macOS developer toolchain."
  (upascal--tool-program-name
   configured "LLDB_DAP" '("lldb-dap")
   (upascal--lldb-dap-platform-paths)))

(defun upascal--read-file (file)
  "Return contents of FILE as a string, or nil if it cannot be read."
  (when (and file (file-readable-p file))
    (with-temp-buffer
      (let ((coding-system-for-read 'utf-8))
        (insert-file-contents file))
      (buffer-string))))

(provide 'upascal-util)

;;; upascal-util.el ends here
