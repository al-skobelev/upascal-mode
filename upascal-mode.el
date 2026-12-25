;;; upascal-mode.el --- Major mode for Free Pascal and Delphi  -*- lexical-binding: t; -*-

;; Copyright (C) 2026

;; Author: upascal-mode contributors
;; Version: 0.1.0
;; Keywords: languages pascal tree-sitter fpc delphi
;; Package-Requires: ((emacs "29.1") (transient "0.3.0"))

;; This file is not part of GNU Emacs.

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;;; Commentary:

;; Major mode for Editing Free Pascal (including Unleashed Free Pascal)
;; and Delphi source code.  Font locking and structural editing are
;; powered by tree-sitter; compilation, syntax checking, debugging and
;; Eglot integration live in sibling modules.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'easymenu)
(require 'transient)
(require 'treesit)
(require 'upascal-util)
(require 'upascal-keywords)
(require 'upascal-format)
(require 'upascal-compile)
(require 'upascal-check)
(require 'upascal-debug)
(require 'upascal-eglot)

(unless (assoc 'pascal treesit-language-source-alist)
  (add-to-list 'treesit-language-source-alist
               '(pascal "https://github.com/Isopod/tree-sitter-pascal"
                 "master")))

(defcustom upascal-enable-flymake t
  "When non-nil, enable Flymake syntax checking in `upascal-mode'."
  :group 'upascal
  :type 'boolean
  :safe #'booleanp)

(defcustom upascal-eglot-auto-start nil
  "When non-nil, start Eglot automatically in `upascal-mode' buffers."
  :group 'upascal
  :type 'boolean
  :safe #'booleanp)

(defun upascal--names-regexp (names)
  "Return a tree-sitter query regexp matching NAMES case-insensitively."
  (when names
    (format "(?i)^&?(%s)$"
            (mapconcat (lambda (name)
                         (regexp-quote (downcase name)))
                       names "|"))))

(defun upascal--font-lock-rules ()
  "Return `treesit-font-lock-rules' for Pascal."
  (let* ((type-re (upascal--names-regexp upascal-builtin-types))
         (function-re (upascal--names-regexp upascal-builtin-functions))
         (specs
          (list
           :language 'pascal
           :feature 'comment
           '((comment) @font-lock-comment-face)

           :language 'pascal
           :feature 'preprocessor
           '((pp) @font-lock-preprocessor-face)

           :language 'pascal
           :feature 'keyword
           `([,@(mapcar #'list upascal--keyword-nodes)]
             @font-lock-keyword-face)

           :language 'pascal
           :feature 'keyword
           "((identifier) @font-lock-keyword-face
             (#match? @font-lock-keyword-face
                      \"(?i)^(otherwise|sealed|safecall)$\"))"

           :language 'pascal
           :feature 'constant
           `([,@(mapcar #'list upascal--constant-nodes)]
             @font-lock-constant-face)

           :language 'pascal
           :feature 'operator
           `([,@(mapcar #'list upascal--operator-nodes)]
             @font-lock-operator-face)

           :language 'pascal
           :feature 'delimiter
           '(["," "." ":" ";" ".." (kEndDot)] @font-lock-delimiter-face)

           :language 'pascal
           :feature 'bracket
           '(["(" ")" "[" "]"] @font-lock-bracket-face)

           :language 'pascal
           :feature 'string
           '((literalString) @font-lock-string-face
             (literalChar) @font-lock-string-face)

           :language 'pascal
           :feature 'number
           '((literalNumber) @font-lock-number-face)

           :language 'pascal
           :feature 'type
           '((declType name: (identifier) @font-lock-type-face)
             (declType name: (genericTpl entity: (identifier)
                                         @font-lock-type-face))
             (declType name: (genericDot (identifier) @font-lock-type-face))
             (moduleName (identifier) @font-lock-type-face)
             (typeref (identifier) @font-lock-type-face)
             (typerefDot (identifier) @font-lock-type-face)
             (typerefTpl entity: (identifier) @font-lock-type-face)
             (typerefPtr operand: (identifier) @font-lock-type-face)
             (typerefArgs (identifier) @font-lock-type-face)
             (genericArg name: (identifier) @font-lock-type-face)
             (genericArg type: (typeref) @font-lock-type-face)
             (declClass parent: (typeref) @font-lock-type-face)
             (declIntf parent: (typeref) @font-lock-type-face)
             (declHelper parent: (typeref) @font-lock-type-face)
             (exprTpl entity: (identifier) @font-lock-type-face)
             (exprTpl args: (identifier) @font-lock-type-face))

           :language 'pascal
           :feature 'definition
           '((declProc name: (identifier) @font-lock-function-name-face)
             (declProc name: (operatorName) @font-lock-function-name-face)
             (declProc name: (genericTpl entity: (identifier)
                                         @font-lock-function-name-face))
             (declProc name: (genericDot lhs: (identifier)
                                         @font-lock-type-face
                                         rhs: (identifier)
                                         @font-lock-function-name-face))
             (declProc name: (genericDot
                              lhs: (genericTpl
                                    entity: (identifier)
                                    @font-lock-type-face)
                              rhs: (identifier)
                              @font-lock-function-name-face))
             (declProc name: (genericDot rhs: (genericTpl
                                               entity: (identifier)
                                               @font-lock-function-name-face)))
             (declProp name: (identifier) @font-lock-property-name-face)
             (declVar name: (identifier) @font-lock-variable-name-face)
             (declField name: (identifier) @font-lock-property-name-face)
             (declConst name: (identifier) @font-lock-constant-face)
             (declEnumValue name: (identifier) @font-lock-constant-face)
             (declArg name: (identifier) @font-lock-variable-name-face)
             (exceptionHandler variable: (identifier)
                               @font-lock-variable-name-face)
             (recInitializerField name: (identifier)
                                  @font-lock-variable-name-face)
             (declLabel name: (identifier) @font-lock-constant-face)
             (label (identifier) @font-lock-constant-face)
             (caseLabel (identifier) @font-lock-constant-face))

           :language 'pascal
           :feature 'function
           '((exprCall entity: (identifier) @font-lock-function-call-face)
             (exprCall entity: (exprDot rhs: (identifier)
                                        @font-lock-function-call-face))
             (exprCall entity: (exprTpl entity: (identifier)
                                        @font-lock-function-call-face))
             (exprCall entity: (inherited _ (identifier)
                                         @font-lock-function-call-face))
             (statement (identifier) @font-lock-function-call-face)
             (statement (exprDot rhs: (identifier)
                                 @font-lock-function-call-face))
             (statement (exprTpl entity: (identifier)
                                 @font-lock-function-call-face))
             (statement (exprDot rhs: (exprTpl
                                       entity: (identifier)
                                       @font-lock-function-call-face)))
             (inherited _ (identifier) @font-lock-function-call-face)
             (exprCall entity: (exprDot
                                lhs: (exprTpl
                                      entity: (identifier)
                                      @font-lock-function-call-face))))

           :language 'pascal
           :feature 'property
           '((exprDot rhs: (identifier) @font-lock-property-use-face)
             (declProp (kRead) getter: (identifier)
                       @font-lock-variable-use-face)
             (declProp (kWrite) setter: (identifier)
                       @font-lock-variable-use-face)
             (declProp getter: (identifier)
                       @font-lock-variable-use-face))

           :language 'pascal
           :feature 'variable
           '((assignment lhs: (identifier) @font-lock-variable-use-face)
             (with entity: (identifier) @font-lock-variable-use-face)
             (with entity: (exprDot rhs: (identifier)
                                    @font-lock-variable-use-face))))))
    (when type-re
      (setq specs
            (append
             specs
             (list :language 'pascal :feature 'builtin :override 'keep
                   (format "((identifier) @font-lock-type-face\n (#match? @font-lock-type-face \"%s\"))"
                           type-re)))))
    (when function-re
      (setq specs
            (append
             specs
             (list :language 'pascal :feature 'builtin :override 'keep
                   (format "((identifier) @font-lock-builtin-face\n (#match? @font-lock-builtin-face \"%s\"))"
                           function-re)))))
    (setq specs
          (append
           specs
           (list :language 'pascal :feature 'error
                 '(((ERROR) @font-lock-warning-face)
                   ((ERROR (identifier)) @font-lock-warning-face)))))
    (apply #'treesit-font-lock-rules specs)))

(defconst upascal--font-lock-feature-list
  '((comment preprocessor keyword string number constant)
    (type definition function property)
    (variable operator delimiter bracket builtin)
    (error))
  "Feature levels for `treesit-font-lock-feature-list'.")

;;; Syntax helpers

(defvar upascal-mode-syntax-table
  (let ((table (make-syntax-table)))
    (modify-syntax-entry ?_ "w" table)
    (modify-syntax-entry ?& "_" table)
    (modify-syntax-entry ?\' "\"" table)
    (modify-syntax-entry ?{ "<" table)
    (modify-syntax-entry ?} ">" table)
    (modify-syntax-entry ?/ ". 12b" table)
    (modify-syntax-entry ?\n "> b" table)
    (modify-syntax-entry ?\( "()" table)
    (modify-syntax-entry ?\) ")(" table)
    (modify-syntax-entry ?\[ "(]" table)
    (modify-syntax-entry ?\] ")[" table)
    (modify-syntax-entry ?. "." table)
    table)
  "Syntax table for `upascal-mode'.")

(defun upascal--literal-string-node-at (pos)
  "Return the tree-sitter literalString node containing POS, or nil."
  (when (and (fboundp 'treesit-language-available-p)
             (treesit-language-available-p 'pascal))
    (let ((node (treesit-node-at pos 'pascal)))
      (while (and node
                  (not (equal (treesit-node-type node) "literalString")))
        (setq node (treesit-node-parent node)))
      node)))

(defun upascal-syntax-propertize (start end)
  "Apply syntax properties for `(* *)' comments and `''' escapes.
START and END delimit the region to propertize."
  (let ((start (max (point-min) (1- start)))
        (end (min (point-max) (1+ end))))
    (remove-text-properties start end '(syntax-table nil))
    (save-excursion
      (goto-char start)
      ;; Always paired comment delimiters.
      (while (re-search-forward "([*]\\|[*])" end t)
        (let ((begin (match-beginning 0))
              (finish (match-end 0)))
          (if (string= (match-string-no-properties 0) "(*")
              (progn
                (put-text-property
                 begin (1+ begin) 'syntax-table (string-to-syntax ". 1"))
                (put-text-property
                 (1+ begin) finish 'syntax-table (string-to-syntax ". 2")))
            (put-text-property
             begin (1+ begin) 'syntax-table (string-to-syntax ". 3"))
            (put-text-property
             (1+ begin) finish 'syntax-table (string-to-syntax ". 4")))))
      ;; Doubled quotes inside string literals must not end the string.
      (goto-char start)
      (while (re-search-forward "''" end t)
        (let* ((begin (match-beginning 0))
               (finish (match-end 0))
               (node (upascal--literal-string-node-at begin)))
          (when (and node
                     (< (treesit-node-start node) begin)
                     (< finish (treesit-node-end node)))
            (put-text-property
             begin (1+ begin) 'syntax-table (string-to-syntax "."))
            (put-text-property
             (1- finish) finish 'syntax-table (string-to-syntax "."))))))))

;;; Imenu and navigation

(defun upascal--name-node-text (node)
  "Return text of the name node of NODE, or nil."
  (when node
    (let ((name (or (treesit-node-child-by-field-name node "name")
                    (treesit-node-child-by-field-name node "header"))))
      (when name
        (treesit-node-text name t)))))

(defun upascal--module-name (node)
  "Return the module name of program, unit or library NODE."
  (let ((module (cl-loop for child in (treesit-node-children node t)
                         when (equal (treesit-node-type child) "moduleName")
                         return child)))
    (when module (treesit-node-text module t))))

(defun upascal--defun-name (node)
  "Return the name of defun NODE for Imenu and `add-log'."
  (let ((type (upascal--node-type node)))
    (cond
     ((member type '("program" "library" "unit"))
      (upascal--module-name node))
     ((equal type "defProc")
      (upascal--name-node-text
       (treesit-node-child-by-field-name node "header")))
     ((member type '("declProc" "declProp" "declType"))
      (upascal--name-node-text node))
     ((member type '("declClass" "declIntf" "declHelper"))
      (let ((parent (upascal--node-parent node)))
        (when (and parent (equal (upascal--node-type parent) "declType"))
          (upascal--name-node-text parent))))
     (t nil))))

(defun upascal--imenu-variable-name (node)
  "Return the name of declaration NODE for Imenu."
  (or (upascal--name-node-text node)
      (when-let* ((name (treesit-node-child-by-field-name node "name")))
        (treesit-node-text name t))))

;;; Mode definition

(defvar upascal-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "C-c C-c") #'upascal-compile)
    (define-key map (kbd "C-c C-r") #'upascal-run)
    (define-key map (kbd "C-c C-v") #'upascal-check-syntax)
    (define-key map (kbd "C-c C-d") #'upascal-debug)
    (define-key map (kbd "C-c C-f") #'upascal-format-buffer)
    (define-key map (kbd "C-c C-e") #'upascal-eglot-ensure)
    (define-key map (kbd "C-c .") #'upascal-transient)
    map)
  "Keymap for `upascal-mode'.")

(easy-menu-define upascal-mode-menu upascal-mode-map
  "Menu for `upascal-mode'."
  '("Pascal"
    ["Compile" upascal-compile t]
    ["Compile File" upascal-compile-file t]
    ["Compile Project" upascal-compile-project t]
    ["Run" upascal-run t]
    "--"
    ["Check Syntax" upascal-check-syntax t]
    ["Debug" upascal-debug t]
    "--"
    ["Format Buffer" upascal-format-buffer t]
    ["Format Region" upascal-format-region :active mark-active]
    ["Format Identifiers" upascal-format-identifiers-buffer t]
    ["Format Spacing" upascal-format-spacing-buffer t]
    ["Indent Buffer" upascal-indent-buffer t]
    "--"
    ["Start Eglot" upascal-eglot-ensure
     :active (not (and (fboundp 'eglot-managed-p)
                       (eglot-managed-p)))]
    ["Install Grammar" upascal-install-grammar
     :active (not (and (fboundp 'treesit-language-available-p)
                       (treesit-language-available-p 'pascal)))]
    ["Transient Menu" upascal-transient t]
    "--"
    ["Customize" (customize-group 'upascal) t]))

(defun upascal-transient--cycle (symbol values)
  "Cycle SYMBOL through VALUES and return the new value."
  (let* ((current (symbol-value symbol))
         (tail (memq current values))
         (next (or (cadr tail) (car values))))
    (set symbol next)
    next))

(transient-define-suffix upascal-transient-keyword-case ()
  "Cycle `upascal-format-keyword-case'."
  :transient t
  (interactive)
  (message "Keyword case: %S"
           (upascal-transient--cycle 'upascal-format-keyword-case
                                     '(nil lower upper capitalize))))

(transient-define-suffix upascal-transient-operator-spacing ()
  "Cycle `upascal-format-space-around-operators'."
  :transient t
  (interactive)
  (message "Operator spacing: %S"
           (upascal-transient--cycle 'upascal-format-space-around-operators
                                     '(keep remove nil))))

(transient-define-suffix upascal-transient-argument-spacing ()
  "Cycle `upascal-format-space-before-routine-args'."
  :transient t
  (interactive)
  (message "Argument spacing: %S"
           (upascal-transient--cycle 'upascal-format-space-before-routine-args
                                     '(keep remove nil))))

(transient-define-suffix upascal-transient-customize ()
  "Customize UPascal settings."
  (interactive)
  (customize-group 'upascal))

(transient-define-prefix upascal-transient ()
  "UPascal command menu."
  ["UPascal"
   [("c" "Compile" upascal-compile)
    ("f" "Compile file" upascal-compile-file)
    ("p" "Compile project" upascal-compile-project)
    ("r" "Run" upascal-run)
    ("v" "Check syntax" upascal-check-syntax)
    ("d" "Debug" upascal-debug)]
   [("b" "Format buffer" upascal-format-buffer)
    ("i" "Format identifiers" upascal-format-identifiers-buffer)
    ("s" "Format spacing" upascal-format-spacing-buffer)
    ("n" "Indent buffer" upascal-indent-buffer)
    ("k" "Cycle keyword case" upascal-transient-keyword-case)
    ("o" "Cycle operator spacing" upascal-transient-operator-spacing)
    ("a" "Cycle argument spacing" upascal-transient-argument-spacing)]
   [("e" "Start Eglot" upascal-eglot-ensure)
    ("g" "Install grammar" upascal-install-grammar)
    ("R" "Reload package" upascal-reload)
    ("u" "Customize" upascal-transient-customize)]])

;;;###autoload
(add-to-list 'auto-mode-alist
             '("\\.\\(?:pas\\|pp\\|p\\|inc\\|dpr\\|lpr\\|dpk\\)\\'"
               . upascal-mode))

;;;###autoload
(add-to-list 'interpreter-mode-alist '("instantfpc" . upascal-mode))

(defun upascal-install-grammar ()
  "Install the tree-sitter Pascal grammar used by `upascal-mode'."
  (interactive)
  (unless (treesit-language-available-p 'pascal)
    (add-to-list 'treesit-language-source-alist
                 '(pascal "https://github.com/Isopod/tree-sitter-pascal"
                   "master"))
    (treesit-install-language-grammar 'pascal)))

(defvar upascal--fallback-keywords
  (let ((words (append upascal--keyword-nodes
                       upascal--constant-nodes)))
    (list (cons (concat "\\_<"
                        (regexp-opt
                         (mapcar (lambda (symbol)
                                   (downcase (substring (symbol-name symbol) 1)))
                                 words))
                        "\\_>")
                'font-lock-keyword-face)
          '("\\_<[0-9]+\\(?:\\.[0-9]+\\)?\\_>" . font-lock-number-face)
          '("\\$[0-9a-fA-F]+" . font-lock-number-face)))
  "Fallback font-lock keywords used when tree-sitter is unavailable.")

(defun upascal--setup-treesit ()
  "Configure tree-sitter support in the current buffer."
  (treesit-parser-create 'pascal)
  (setq-local treesit-font-lock-settings (upascal--font-lock-rules))
  (setq-local treesit-font-lock-feature-list upascal--font-lock-feature-list)
  (setq-local treesit-defun-type-regexp
              "\\`\\(?:defProc\\|declType\\|declClass\\|declIntf\\|declHelper\\)\\'")
  (setq-local treesit-defun-name-function #'upascal--defun-name)
  (setq-local treesit-simple-imenu-settings
              `((nil "\\`\\(?:program\\|library\\|unit\\)\\'" nil
                     upascal--defun-name)
                ("Types" "\\`declType\\'" nil upascal--defun-name)
                ("Properties" "\\`declProp\\'" nil upascal--defun-name)
                ("Procedures" "\\`\\(?:defProc\\|declProc\\)\\'"
                 ,(lambda (node)
                    (not (and (equal (treesit-node-type node) "declProc")
                              (equal (upascal--node-type
                                      (treesit-node-parent node))
                                     "defProc"))))
                 upascal--defun-name)
                ("Variables" "\\`\\(?:declVar\\|declField\\)\\'" nil
                 upascal--imenu-variable-name)
                ("Constants" "\\`\\(?:declConst\\|declEnumValue\\)\\'" nil
                 upascal--imenu-variable-name)))
  (setq-local treesit-outline-predicate
              "\\`\\(?:defProc\\|declType\\|declClass\\|declIntf\\|declHelper\\)\\'")
  (treesit-major-mode-setup)
  (setq-local indent-line-function #'upascal-indent-line))

(defun upascal--setup-flymake-and-eglot ()
  "Enable Flymake and optional Eglot in the current buffer."
  (when (and upascal-enable-flymake
             (fboundp 'upascal-flymake-setup)
             (not (bound-and-true-p flycheck-mode))
             (not (bound-and-true-p global-flycheck-mode)))
    (upascal-flymake-setup))
  (when upascal-eglot-auto-start
    (upascal-eglot-ensure)))

;;;###autoload
(define-derived-mode upascal-mode prog-mode "UPascal"
  "Major mode for editing Free Pascal and Delphi code.

This mode uses tree-sitter for font locking, Imenu, navigation and
indentation.  Compilation, syntax checking and debugging commands are
provided by `upascal-compile', `upascal-check' and `upascal-debug'.
\\{upascal-mode-map}"
  :syntax-table upascal-mode-syntax-table
  (setq-local case-fold-search t)
  (setq-local parse-sexp-lookup-properties t)
  (setq-local parse-sexp-ignore-comments t)
  (setq-local comment-start "{ ")
  (setq-local comment-end " }")
  (setq-local comment-start-skip "\\(?://+\\|{\\|(\\*\\)\\s-*")
  (setq-local comment-use-syntax t)
  (setq-local comment-style 'extra-line)
  (setq-local indent-line-function #'upascal-indent-line)
  (setq-local syntax-propertize-function #'upascal-syntax-propertize)
  (setq-local font-lock-defaults nil)
  (if (treesit-ready-p 'pascal t)
      (upascal--setup-treesit)
    (message "upascal-mode: Pascal tree-sitter grammar is missing; run M-x upascal-install-grammar")
    (setq-local font-lock-defaults '(upascal--fallback-keywords)))
  (upascal--setup-flymake-and-eglot)
  (run-hooks 'upascal-mode-hook))

;;; Reloading after package updates

(defconst upascal--features
  '(upascal-mode upascal-eglot upascal-debug upascal-check
    upascal-compile upascal-format upascal-keywords upascal-util)
  "Features unloaded by `upascal-unload'.")

(defun upascal-unload ()
  "Unload all upascal-mode modules.
This makes the next `require' load the current files from `load-path',
which is useful after editing or updating the package in place."
  (interactive)
  (dolist (feature upascal--features)
    (when (featurep feature)
      (unload-feature feature t)))
  (message "upascal-mode unloaded; run M-x upascal-mode or require it again"))

(defun upascal-reload ()
  "Unload and load upascal-mode again from the current files."
  (interactive)
  (upascal-unload)
  (require 'upascal-mode)
  (message "upascal-mode reloaded"))

(provide 'upascal-mode)

;;; upascal-mode.el ends here
