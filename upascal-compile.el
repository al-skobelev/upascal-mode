;;; upascal-compile.el --- Compile and run support for upascal-mode  -*- lexical-binding: t; -*-

;;; Commentary:

;; Build commands for Free Pascal and Lazarus projects, compiler error
;; parsing for Compilation mode, and execution of built programs.

;;; Code:

(require 'cl-lib)
(require 'compile)
(require 'comint)
(require 'subr-x)
(require 'upascal-util)

(defcustom upascal-fpc-program nil
  "Path to the Free Pascal compiler.
When nil, check the FPC environment variable, then `fpc' and `fpc.sh'
in `exec-path'.  A sibling `fpc.sh' wrapper is preferred when present."
  :group 'upascal
  :type '(choice (const :tag "Auto" nil) file))

(defcustom upascal-lazbuild-program nil
  "Path to Lazarus `lazbuild'.
When nil, check the LAZBUILD environment variable, the layout around
the detected FPC binary, and `exec-path'."
  :group 'upascal
  :type '(choice (const :tag "Auto" nil) file))

(defcustom upascal-delphi-program "dcc32"
  "Command name or path of the Delphi command-line compiler."
  :group 'upascal
  :type 'string)

(defcustom upascal-build-system 'auto
  "Build system used by `upascal-compile'.
`auto' selects lazbuild for Lazarus projects and FPC for source files."
  :group 'upascal
  :type '(choice (const auto) (const fpc) (const lazbuild)
                 (const delphi)))

(defcustom upascal-fpc-options nil
  "Extra command-line options passed to FPC."
  :group 'upascal
  :type '(repeat string))

(defcustom upascal-compile-options nil
  "Additional options passed to FPC and lazbuild when compiling."
  :group 'upascal
  :type '(repeat string))

(defcustom upascal-debug-compile-options '("-g" "-gl" "-O-")
  "Options added to FPC when compiling for debugging."
  :group 'upascal
  :type '(repeat string))

(defcustom upascal-lazbuild-options nil
  "Extra command-line options passed to lazbuild."
  :group 'upascal
  :type '(repeat string))

(defcustom upascal-build-directory nil
  "Directory for compiler output.
When nil, FPC puts the executable and unit files next to the source.
A relative value is resolved against the source directory."
  :group 'upascal
  :type '(choice (const :tag "Source directory" nil) directory))

(defcustom upascal-run-args nil
  "Default argument list passed to the compiled program."
  :group 'upascal
  :type '(repeat string))

(defcustom upascal-run-compiles t
  "When non-nil, `upascal-run' compiles the program before running it."
  :group 'upascal
  :type 'boolean
  :safe #'booleanp)

(defcustom upascal-run-buffer-name "*upascal-run*"
  "Buffer name used by `upascal-run'."
  :group 'upascal
  :type 'string)

(defconst upascal-error-regexp
  "^\\([^(\n]+\\)(\\([0-9]+\\)\\(?:,\\([0-9]+\\)\\)?) \\(?:Fatal\\|Error\\|Warning\\|Hint\\|Note\\):"
  "Regexp matching FPC, Lazarus and Delphi error locations.")

(add-to-list 'compilation-error-regexp-alist-alist
             (list 'upascal upascal-error-regexp 1 2 3))
(add-to-list 'compilation-error-regexp-alist 'upascal)

(define-derived-mode upascal-compilation-mode compilation-mode "UPascal-Compile"
  "Compilation mode for Pascal builds.")

(defun upascal--fpc-executable ()
  "Return the FPC executable, or signal a user error."
  (let ((exe (upascal--fpc-program-name upascal-fpc-program)))
    (unless (and (stringp exe) (file-executable-p exe))
      (user-error "FPC not found; set `upascal-fpc-program'"))
    exe))

(defun upascal--lazbuild-executable ()
  "Return lazbuild, or signal a user error."
  (let ((exe (upascal--lazbuild-program-name upascal-lazbuild-program)))
    (unless (and (stringp exe) (file-executable-p exe))
      (user-error "lazbuild not found; set `upascal-lazbuild-program'"))
    exe))

(defun upascal--delphi-executable ()
  "Return the Delphi compiler, or signal a user error."
  (let ((exe (upascal-find-program upascal-delphi-program)))
    (unless (and (stringp exe) (file-executable-p exe))
      (user-error "Delphi compiler not found; set `upascal-delphi-program'"))
    exe))

(defun upascal--project-file-in-dir (dir)
  "Return the preferred project file in DIR, or nil."
  (let* ((priority '("\\.lpi\\'" "\\.lpk\\'" "\\.lpr\\'" "\\.dpr\\'"
                     "\\.dproj\\'"))
         (found nil))
    (cl-loop for regexp in priority
             do (setq found
                      (cl-loop for file in (directory-files dir t regexp)
                               when (and (not (string-prefix-p "."
                                                               (file-name-nondirectory file)))
                                         (file-readable-p file))
                               return file))
             while (not found))
    found))

(defun upascal--find-project-file (&optional start-dir)
  "Find a Lazarus or Delphi project file at or above START-DIR."
  (let* ((dir (file-name-as-directory
               (expand-file-name (or start-dir default-directory))))
         (found nil))
    (while (and dir (not found))
      (setq found (upascal--project-file-in-dir dir))
      (when (not found)
        (let ((parent (file-name-directory (directory-file-name dir))))
          (if (or (null parent) (equal parent dir))
              (setq dir nil)
            (setq dir parent)))))
    found))

(defun upascal--build-system-for-file (file)
  "Return the build system symbol for FILE."
  (if (eq upascal-build-system 'auto)
      (let* ((project (or (and (string-match-p
                                "\\.\\(?:lpi\\|lpk\\)\\'" file)
                               file)
                          (upascal--find-project-file
                           (file-name-directory file)))))
        (cond
         ((and project (string-match-p "\\.\\(?:lpi\\|lpk\\)\\'" project))
          'lazbuild)
         ((and (string-match-p "\\.dpr\\'" file)
               (let ((delphi (upascal-find-program upascal-delphi-program)))
                 (and (stringp delphi) (file-executable-p delphi))))
          'delphi)
         (t 'fpc)))
    upascal-build-system))

(defun upascal--build-directory-for (file)
  "Return the output directory for FILE, creating it if needed."
  (when upascal-build-directory
    (let ((dir (expand-file-name
                upascal-build-directory
                (file-name-directory file))))
      (make-directory dir t)
      dir)))

(defun upascal--fpc-output-args (outdir)
  "Return `-FE' and `-FU' arguments for OUTDIR."
  (when outdir
    (list (concat "-FE" outdir) (concat "-FU" outdir))))

(defun upascal--fpc-command-args (file options &optional outdir)
  "Return FPC argument list for FILE with OPTIONS and OUTDIR."
  (append upascal-fpc-options
          (upascal--fpc-output-args outdir)
          (when (and (string-match-p "\\.dpr\\'" file)
                     (not (cl-some (lambda (arg)
                                     (string-prefix-p "-M" arg))
                                   (append upascal-fpc-options options))))
            (list "-Mdelphi"))
          options
          (list file)))

(defun upascal--fpc-command-string (file options &optional outdir)
  "Return a shell command string compiling FILE with OPTIONS."
  (let ((exe (upascal--fpc-executable))
        (args (upascal--fpc-command-args file options outdir)))
    (mapconcat #'shell-quote-argument (cons exe args) " ")))

(defun upascal--lazbuild-command-string (project)
  "Return a shell command string building PROJECT with lazbuild."
  (let ((exe (upascal--lazbuild-executable)))
    (mapconcat #'shell-quote-argument
               (cons exe (upascal--lazbuild-args project))
               " ")))

(defun upascal--delphi-command-string (file)
  "Return a shell command string compiling FILE with dcc32."
  (let ((exe (upascal--delphi-executable)))
    (mapconcat #'shell-quote-argument
               (append (list exe) upascal-compile-options (list file))
               " ")))

(defun upascal--start-compilation (command dir &optional buffer-name)
  "Run COMMAND in DIR and show a compilation buffer.
BUFFER-NAME defaults to \"*upascal-compile*\"."
  (let ((default-directory (file-name-as-directory dir))
        (name (or buffer-name "*upascal-compile*")))
    (compilation-start command #'upascal-compilation-mode
                       (lambda (_) name))))

(defun upascal--compile-target-for-buffer ()
  "Return a plist describing how to compile the current buffer.
Keys are :system, :file and :dir."
  (let* ((file (or (buffer-file-name) (user-error "Buffer has no file")))
         (system (upascal--build-system-for-file file))
         (project (and (eq system 'lazbuild)
                       (or (and (string-match-p
                                 "\\.\\(?:lpi\\|lpk\\)\\'" file)
                                file)
                           (upascal--find-project-file
                            (file-name-directory file))))))
    (pcase system
      ('lazbuild
       (list :system 'lazbuild
             :file (or project (user-error "No *.lpi or *.lpk file found"))
             :dir (file-name-directory project)))
      ('delphi
       (list :system 'delphi :file file
             :dir (file-name-directory file)))
      (_
       (list :system 'fpc :file file
             :dir (file-name-directory file))))))

(defun upascal--build-command (target)
  "Return the compile command string for TARGET plist."
  (pcase (plist-get target :system)
    ('lazbuild
     (upascal--lazbuild-command-string (plist-get target :file)))
    ('delphi
     (upascal--delphi-command-string (plist-get target :file)))
    (_
     (upascal--fpc-command-string
      (plist-get target :file)
      upascal-compile-options
      (upascal--build-directory-for (plist-get target :file))))))

;;;###autoload
(defun upascal-compile (&optional edit)
  "Compile the current file or project.
With prefix argument EDIT, prompt for the full command."
  (interactive "P")
  (let* ((target (upascal--compile-target-for-buffer))
         (command (upascal--build-command target)))
    (when edit
      (setq command (read-shell-command "Compile command: " command)))
    (upascal--start-compilation command (plist-get target :dir))))

;;;###autoload
(defun upascal-compile-file ()
  "Compile the current buffer as a single FPC source file."
  (interactive)
  (let* ((file (or (buffer-file-name) (user-error "Buffer has no file")))
         (command (upascal--fpc-command-string
                   file upascal-compile-options
                   (upascal--build-directory-for file))))
    (upascal--start-compilation command (file-name-directory file))))

;;;###autoload
(defun upascal-compile-project (&optional project)
  "Build a Lazarus project with lazbuild.
PROJECT defaults to the project file found near the current buffer."
  (interactive)
  (let* ((found (upascal--find-project-file))
         (file (or project
                   (if (and found
                            (string-match-p "\\.\\(?:lpi\\|lpk\\)\\'" found))
                       found
                     (read-file-name "Project file: " default-directory
                                     nil t)))))
    (when (and file (not (file-readable-p file)))
      (user-error "Project file not readable: %s" file))
    (let ((command (upascal--lazbuild-command-string
                    (expand-file-name file))))
      (upascal--start-compilation command (file-name-directory file)))))

(defun upascal--source-looks-like-program-p (file)
  "Return non-nil when FILE looks like a program or library source."
  (or (string-match-p "\\.\\(?:lpr\\|dpr\\)\\'" file)
      (when-let* ((contents (upascal--read-file file)))
        (string-match-p
         "^[ \t]*\\(?:program\\|library\\)\\_>" contents))))

(defun upascal--lpi-main-file (project)
  "Return the main source file declared in Lazarus PROJECT."
  (when-let* ((contents (upascal--read-file project)))
    (when (string-match
           "Filename[ \t]+Value=\"\\([^\"]+\\.\\(?:lpr\\|pas\\)\\)\""
           contents)
      (expand-file-name (match-string 1 contents)
                        (file-name-directory project)))))

(defun upascal--main-source-file (&optional prompt)
  "Find the main program source file for the current buffer.
When PROMPT is non-nil, ask the user if it cannot be found."
  (let* ((current (buffer-file-name))
         (project (or (and current
                           (upascal--find-project-file
                            (file-name-directory current)))))
         (candidate
          (cond
           ((and current (upascal--source-looks-like-program-p current))
            current)
           ((and project (upascal--lpi-main-file project)))
           ((and project
                 (cl-loop for file in (directory-files
                                       (file-name-directory project) t
                                       "\\.\\(?:lpr\\|dpr\\)\\'")
                          when (file-readable-p file)
                          return file)))
           (current))))
    (cond
     ((and candidate (upascal--source-looks-like-program-p candidate))
      candidate)
     (prompt
      (read-file-name "Program source: " default-directory nil t))
     (t (user-error "Cannot find the program source; use `upascal-run' from a program file")))))

(defun upascal--lazarus-project-for-file (file)
  "Return the Lazarus project file for FILE, or nil."
  (let ((project (or (and (string-match-p "\\.\\(?:lpi\\|lpk\\)\\'" file)
                          file)
                     (upascal--find-project-file
                      (file-name-directory file)))))
    (and project
         (string-match-p "\\.\\(?:lpi\\|lpk\\)\\'" project)
         project)))

(defun upascal--lpi-executable-name (project)
  "Return the executable file name declared in Lazarus PROJECT."
  (when-let* ((contents (upascal--read-file project)))
    (when (string-match
           "<Target>[ \t\r\n]*<Filename[ \t\r\n]+Value=\"\\([^\"]+\\)\""
           contents)
      (match-string 1 contents))))

(defun upascal--lazbuild-executable-path (project)
  "Return the executable path produced for Lazarus PROJECT."
  (let* ((directory (file-name-directory project))
         (name (or (upascal--lpi-executable-name project)
                   (file-name-sans-extension
                    (file-name-nondirectory project))))
         (primary (expand-file-name
                   (if (and (eq system-type 'windows-nt)
                            (not (string-match-p "\\.exe\\'" name)))
                       (concat name ".exe")
                     name)
                   directory))
         (fallback (expand-file-name
                    (file-name-sans-extension
                     (file-name-nondirectory project))
                    directory)))
    (if (file-executable-p primary) primary fallback)))

(defun upascal--executable-path-for-source (file)
  "Return the executable path produced for source FILE."
  (let* ((dir (or (upascal--build-directory-for file)
                  (file-name-directory file)))
         (name (file-name-sans-extension (file-name-nondirectory file))))
    (expand-file-name
     (if (eq system-type 'windows-nt) (concat name ".exe") name)
     dir)))

(defun upascal--lazbuild-args (project &optional extra-options)
  "Return arguments for building PROJECT with lazbuild.
EXTRA-OPTIONS override `upascal-compile-options' when non-nil."
  (append upascal-lazbuild-options
          (or extra-options upascal-compile-options)
          (list project)))

(defun upascal--lazbuild-build-sync (project &optional extra-options)
  "Build PROJECT synchronously with lazbuild.
EXTRA-OPTIONS override `upascal-compile-options' when non-nil.
Return a cons cell (STATUS . OUTPUT)."
  (let ((exe (upascal--lazbuild-executable))
        (args (upascal--lazbuild-args project extra-options))
        (default-directory (file-name-as-directory
                            (file-name-directory project))))
    (with-temp-buffer
      (let ((status (apply #'call-process exe nil (list (current-buffer) t)
                           nil args)))
        (cons status (buffer-string))))))

(defun upascal--compile-source-sync (file &optional options)
  "Compile FILE synchronously according to its build system.
OPTIONS are FPC options; they are ignored for lazbuild.
Return a cons cell (STATUS . OUTPUT)."
  (let* ((system (upascal--build-system-for-file file))
         (project (and (eq system 'lazbuild)
                       (upascal--lazarus-project-for-file file))))
    (pcase system
      ('lazbuild
       (if project
           (upascal--lazbuild-build-sync project)
         (user-error "No Lazarus project file found for %s" file)))
      ('delphi
       (let ((exe (upascal--delphi-executable))
             (default-directory (file-name-as-directory
                                 (file-name-directory file))))
         (with-temp-buffer
           (let ((status (apply #'call-process
                                exe nil (list (current-buffer) t)
                                nil (append upascal-compile-options
                                            (list file)))))
             (cons status (buffer-string))))))
      (_ (upascal--compile-file-sync file options)))))

(defun upascal--executable-path-for-file (file)
  "Return the executable path produced for FILE."
  (let* ((system (upascal--build-system-for-file file))
         (project (and (eq system 'lazbuild)
                       (upascal--lazarus-project-for-file file))))
    (pcase system
      ('lazbuild
       (if project
           (upascal--lazbuild-executable-path project)
         (upascal--executable-path-for-source file)))
      ('delphi
       (let ((name (file-name-sans-extension
                    (file-name-nondirectory file))))
         (expand-file-name
          (if (eq system-type 'windows-nt) (concat name ".exe") name)
          (file-name-directory file))))
      (_ (upascal--executable-path-for-source file)))))

(defun upascal--compile-file-sync (file &optional options outdir)
  "Compile FILE synchronously with FPC.
OPTIONS and OUTDIR override the customization values when non-nil.
Return a cons cell (STATUS . OUTPUT)."
  (let* ((exe (upascal--fpc-executable))
         (args (upascal--fpc-command-args
                file
                (or options upascal-compile-options)
                (or outdir (upascal--build-directory-for file))))
         (default-directory (file-name-as-directory
                             (file-name-directory file))))
    (with-temp-buffer
      (let ((status (apply #'call-process exe nil (list (current-buffer) t)
                           nil args)))
        (cons status (buffer-string))))))

(defun upascal--show-compile-output (output)
  "Show compiler OUTPUT in a compilation buffer."
  (let ((buffer (get-buffer-create "*upascal-compile*")))
    (with-current-buffer buffer
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert output)
        (goto-char (point-min))
        (upascal-compilation-mode)))
    (display-buffer buffer)))

(defun upascal--compile-main-for-run ()
  "Compile the main program source synchronously and return its executable."
  (let* ((source (upascal--main-source-file t))
         (result (upascal--compile-source-sync source))
         (output (cdr result)))
    (unless (eq (car result) 0)
      (upascal--show-compile-output output)
      (user-error "Compilation failed"))
    (let ((exe (upascal--executable-path-for-file source)))
      (unless (file-executable-p exe)
        (user-error "Compiled executable not found: %s" exe))
      exe)))

;;;###autoload
(defun upascal-run (&optional arg)
  "Compile and run the current Pascal program.
With prefix argument ARG, prompt for command-line arguments.
The program runs in a Comint buffer."
  (interactive "P")
  (let* ((source (upascal--main-source-file t))
         (exe (if upascal-run-compiles
                  (upascal--compile-main-for-run)
                (upascal--executable-path-for-file source)))
         (args (if arg
                   (split-string-and-unquote
                    (read-string "Program arguments: "))
                 upascal-run-args)))
    (unless (file-executable-p exe)
      (user-error "Executable not found: %s" exe))
    (let* ((buffer (get-buffer-create upascal-run-buffer-name))
           (directory (file-name-directory exe))
           (default-directory directory))
      (with-current-buffer buffer
        (unless (derived-mode-p 'comint-mode)
          (comint-mode))
        (setq default-directory directory)
        (unless (get-buffer-process buffer)
          (erase-buffer)))
      (pop-to-buffer buffer)
      (apply #'make-comint-in-buffer
             "upascal-run" buffer exe nil args))))

(provide 'upascal-compile)

;;; upascal-compile.el ends here
