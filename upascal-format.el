;;; upascal-format.el --- Indentation and formatting for upascal-mode  -*- lexical-binding: t; -*-

;;; Commentary:

;; Configurable indentation based on the tree-sitter syntax tree, plus a
;; built-in formatter and optional ptop integration.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'treesit)
(require 'upascal-util)
(require 'upascal-keywords)

(defcustom upascal-indent-offset 2
  "Number of columns for one Pascal indentation level."
  :group 'upascal
  :type 'integer
  :safe #'integerp)

(defcustom upascal-indent-continuation-offset 2
  "Extra columns for continuation lines."
  :group 'upascal
  :type 'integer
  :safe #'integerp)

(defcustom upascal-indent-align-args t
  "When non-nil, align continued argument lists with the first argument.
When the opening parenthesis is at the end of the line, indentation falls
back to one `upascal-indent-offset' level."
  :group 'upascal
  :type 'boolean
  :safe #'booleanp)

(defcustom upascal-indent-asm t
  "When non-nil, indent statements inside asm blocks."
  :group 'upascal
  :type 'boolean
  :safe #'booleanp)

(defcustom upascal-format-backend 'builtin
  "Formatter used by `upascal-format-buffer' and `upascal-format-region'.
`builtin' reindents the code and applies the whitespace and keyword-case
options.  `ptop' runs the Free Pascal pretty-printer on the buffer."
  :group 'upascal
  :type '(choice (const builtin) (const ptop)))

(defcustom upascal-format-keyword-case 'leave
  "Case policy for Pascal keywords when formatting.
`leave' keeps the source spelling, `lower' and `upper' convert the
whole word, `capitalize' makes the first letter uppercase."
  :group 'upascal
  :type '(choice (const leave) (const lower) (const upper) (const capitalize)))

(defcustom upascal-format-trim-trailing-whitespace t
  "When non-nil, remove trailing whitespace while formatting."
  :group 'upascal
  :type 'boolean
  :safe #'booleanp)

(defcustom upascal-format-align-comments nil
  "Align trailing line comments when non-nil.
A number is the minimum column for aligned comments; t aligns comments
two columns after the longest code fragment in the group."
  :group 'upascal
  :type '(choice (const :tag "Off" nil)
                 (const :tag "Auto" t)
                 (integer :tag "Minimum column")))

(defcustom upascal-ptop-program nil
  "Path to the Free Pascal ptop formatter.
When nil, check the PTOP environment variable, the directory of the
detected FPC binary, and `exec-path'."
  :group 'upascal
  :type '(choice (const :tag "Auto" nil) file))

(defcustom upascal-ptop-options nil
  "Extra command-line options passed to ptop."
  :group 'upascal
  :type '(repeat string))

(defcustom upascal-ptop-config-file nil
  "Optional ptop options file passed with `-c'."
  :group 'upascal
  :type '(choice (const :tag "None" nil) file))

(defconst upascal--delimited-nodes
  '("declArgs" "declPropArgs" "exprArgs" "exprBrackets" "declEnum"
    "typerefArgs" "genericArgs" "arrInitializer" "recInitializer")
  "Node types with comma or semicolon separated items.")

(defconst upascal--continuation-anchor-nodes
  '("assignment" "statement" "varDef" "varAssignDef" "raise" "goto"
    "caseLabel" "declVar" "declConst" "declType" "declField" "declProp"
    "declProc" "declArg" "genericArg" "typeref" "typerefDot" "typerefTpl"
    "typerefPtr" "type" "declArray" "declSet" "declString" "declFile"
    "procAttribute" "procExternal" "defaultValue" "recInitializerField"
    "exprBinary" "exprUnary" "exprCall" "exprDot" "exprTpl" "exprParens"
    "exprBrackets" "exprSubscript" "lambda")
  "Node types that may own a continuation line.")

(defconst upascal--control-nodes
  '("if" "ifElse" "while" "for" "foreach" "with")
  "Control-flow node types with body and condition fields.")

(defconst upascal--body-fields
  '("then" "else" "body")
  "Field names that contain the body of a control construct.")

(defconst upascal--section-nodes
  '("declTypes" "declVars" "declConsts" "declUses" "declExports"
    "declLabels")
  "Declaration section node types.")

;;; Syntax tree helpers

(defun upascal--parser-root ()
  "Return the current tree-sitter root node for Pascal."
  (treesit-parser-root-node (treesit-parser-create 'pascal)))

(defun upascal--node-parent (node)
  "Return the parent of NODE, or nil."
  (and node (treesit-node-parent node)))

(defun upascal--node-type (node)
  "Return the type of NODE as a string, or nil."
  (and node (treesit-node-type node)))

(defun upascal--find-ancestor (node types)
  "Find the nearest ancestor of NODE whose type is in TYPES."
  (let ((cur (upascal--node-parent node))
        (found nil))
    (while (and cur (not found))
      (when (member (treesit-node-type cur) types)
        (setq found cur))
      (setq cur (upascal--node-parent cur)))
    found))

(defun upascal--line-col-at (pos)
  "Return the indentation column of the line containing POS."
  (save-excursion
    (goto-char pos)
    (beginning-of-line)
    (skip-chars-forward " \t")
    (current-column)))

(defun upascal--pos-in-field-p (node field pos)
  "Return non-nil when POS is inside FIELD of NODE."
  (let ((child (treesit-node-child-by-field-name node field)))
    (and child
         (<= (treesit-node-start child) pos)
         (<= pos (treesit-node-end child)))))

(defun upascal--first-child-of-type (node type)
  "Return the first direct child of NODE with node type TYPE."
  (cl-loop for child in (treesit-node-children node)
           when (equal (treesit-node-type child) type)
           return child))

(defun upascal--scope-indent-for-section (container)
  "Return the indentation of the keyword line of CONTAINER."
  (let* ((parent (upascal--node-parent container))
         (ptype (upascal--node-type parent)))
    (cond
     ((null parent) 0)
     ((equal ptype "defProc")
      (upascal--line-col-at (treesit-node-start parent)))
     ((member ptype '("declSection" "declClass" "declIntf" "declHelper"))
      (+ (upascal--line-col-at (treesit-node-start parent))
         upascal-indent-offset))
     ((member ptype '("interface" "implementation" "unit" "program"
                      "library" "root"))
      (upascal--line-col-at (treesit-node-start parent)))
     (t (upascal--line-col-at (treesit-node-start parent))))))

(defun upascal--scope-indent-for-defproc (defproc)
  "Return the indentation of the header of DEFPROC."
  (let* ((parent (upascal--node-parent defproc))
         (ptype (upascal--node-type parent)))
    (cond
     ((null parent) 0)
     ((equal ptype "defProc")
      (+ (upascal--line-col-at (treesit-node-start parent))
         upascal-indent-offset))
     ((member ptype '("implementation" "interface" "unit" "program"
                      "library" "root"))
      (upascal--line-col-at (treesit-node-start parent)))
     (t (upascal--line-col-at (treesit-node-start parent))))))

(defun upascal--indent-for-declproc (node)
  "Return indentation for the declaration header NODE."
  (let* ((parent (upascal--node-parent node))
         (ptype (upascal--node-type parent))
         (header (and parent (equal ptype "defProc")
                      (treesit-node-child-by-field-name parent "header"))))
    (cond
     ((and header (equal (treesit-node-start header)
                         (treesit-node-start node)))
      (upascal--scope-indent-for-defproc parent))
     ((equal ptype "declSection")
      (+ (upascal--line-col-at (treesit-node-start parent))
         upascal-indent-offset))
     ((member ptype '("declClass" "declIntf" "declHelper"))
      (+ (upascal--line-col-at (treesit-node-start parent))
         upascal-indent-offset))
     ((member ptype '("interface" "implementation" "unit" "program"
                      "library" "root"))
      (upascal--line-col-at (treesit-node-start parent)))
     ((equal ptype "defProc")
      (+ (upascal--line-col-at (treesit-node-start parent))
         upascal-indent-offset))
     (t (if parent
            (upascal--line-col-at (treesit-node-start parent))
          0)))))

(defun upascal--indent-for-closing-keyword (node type)
  "Return indentation for closing keyword NODE of TYPE."
  (pcase type
    ((or "kEnd" "kEndDot")
     (let* ((parent (upascal--node-parent node))
            (anchor (or (and parent
                             (member (treesit-node-type parent)
                                     '("block" "asm" "try" "case" "declClass"
                                       "declIntf" "declHelper" "unit" "program"
                                       "library"))
                             parent)
                        (upascal--find-ancestor
                         node '("block" "asm" "try" "case" "declClass"
                                "declIntf" "declHelper" "unit" "program"
                                "library")))))
       (if anchor
           (upascal--line-col-at (treesit-node-start anchor))
         0)))
    ("kUntil"
     (let ((parent (or (and (equal (upascal--node-type (upascal--node-parent node))
                                   "repeat")
                            (upascal--node-parent node))
                       (upascal--find-ancestor node '("repeat")))))
       (if parent
           (upascal--line-col-at (treesit-node-start parent))
         0)))
    ((or "kExcept" "kFinally")
     (let ((parent (or (and (equal (upascal--node-type (upascal--node-parent node))
                                   "try")
                            (upascal--node-parent node))
                       (upascal--find-ancestor node '("try")))))
       (if parent
           (upascal--line-col-at (treesit-node-start parent))
         0)))
    ("kOtherwise"
     (let ((parent (or (and (equal (upascal--node-type (upascal--node-parent node))
                                   "case")
                            (upascal--node-parent node))
                       (upascal--find-ancestor node '("case")))))
       (if parent
           (upascal--line-col-at (treesit-node-start parent))
         0)))
    ("kElse"
     (let* ((parent (upascal--node-parent node))
            (ptype (upascal--node-type parent))
            (anchor (cond
                     ((member ptype '("ifElse" "case")) parent)
                     ((equal ptype "exceptionElse")
                      (upascal--find-ancestor node '("try" "case" "ifElse")))
                     (t (upascal--find-ancestor
                         node '("ifElse" "case" "try"))))))
       (if anchor
           (upascal--line-col-at (treesit-node-start anchor))
         0)))
    (_ 0)))

(defun upascal--indent-for-visibility (node)
  "Return indentation for visibility keyword NODE."
  (let* ((section (or (and (equal (upascal--node-type (upascal--node-parent node))
                                   "declSection")
                            (upascal--node-parent node))
                      (upascal--find-ancestor node '("declSection"))))
         (class (and section
                     (upascal--find-ancestor
                      section '("declClass" "declIntf" "declHelper")))))
    (cond
     (class (upascal--line-col-at (treesit-node-start class)))
     (section (upascal--line-col-at (treesit-node-start section)))
     (t 0))))

(defun upascal--indent-for-begin (node)
  "Return indentation for `begin' keyword NODE."
  (let* ((block (or (and (equal (upascal--node-type (upascal--node-parent node))
                                   "block")
                            (upascal--node-parent node))
                    (upascal--find-ancestor node '("block"))))
         (owner (and block (upascal--node-parent block)))
         (otype (upascal--node-type owner)))
    (cond
     ((null block) 0)
     ((member otype '("defProc" "program" "library"))
      (upascal--line-col-at (treesit-node-start owner)))
     ((member otype '("if" "ifElse" "while" "for" "foreach" "with"
                      "exceptionHandler" "lambda"))
      (upascal--line-col-at (treesit-node-start owner)))
     (t
      (let ((pos (treesit-node-start block)))
        (upascal--indent-general
         block pos
         (save-excursion (goto-char pos) (line-beginning-position))))))))

(defun upascal--indent-for-closing-delimiter (node)
  "Return indentation for a line starting with a closing delimiter.
NODE is the leaf at the start of the line."
  (let ((owner (upascal--find-ancestor node upascal--delimited-nodes)))
    (if owner
        (upascal--line-col-at (treesit-node-start owner))
      nil)))

(defun upascal--indent-args (node)
  "Return indentation for a continuation inside delimited NODE."
  (let* ((children (treesit-node-children node t))
         (first (car children))
         (open-line (line-number-at-pos (treesit-node-start node))))
    (cond
     ((not upascal-indent-align-args)
      (+ (upascal--line-col-at (treesit-node-start node))
         upascal-indent-continuation-offset))
     ((and first
           (= (line-number-at-pos (treesit-node-start first)) open-line))
      (save-excursion
        (goto-char (treesit-node-start first))
        (current-column)))
     (t (+ (upascal--line-col-at (treesit-node-start node))
           upascal-indent-offset)))))

(defun upascal--indent-ancestor (node type start pos line-beg)
  "Return indentation contributed by ancestor NODE.
TYPE and START are NODE's type and start position.  POS is the first
non-whitespace character of the line and LINE-BEG is its beginning."
  (cond
   ;; Continued argument or bracket lists.
   ((and (member type upascal--delimited-nodes)
         (< start line-beg))
    (upascal--indent-args node))

   ;; Case labels and case bodies.
   ((equal type "caseCase")
    (let* ((label (treesit-node-child-by-field-name node "label"))
           (body (treesit-node-child-by-field-name node "body")))
      (if (and body (>= pos (treesit-node-start body)))
          (if label
              (+ (upascal--line-col-at (treesit-node-start label))
                 upascal-indent-offset)
            nil)
        (let ((case-node (upascal--find-ancestor node '("case"))))
          (when case-node
            (+ (upascal--line-col-at (treesit-node-start case-node))
               upascal-indent-offset))))))

   ;; Variant record clauses.
   ((equal type "declVariantClause")
    (let* ((label (upascal--first-child-of-type node "caseLabel"))
           (variant (upascal--find-ancestor node '("declVariant"))))
      (cond
       ((and label
             (>= pos (treesit-node-start label))
             (<= pos (treesit-node-end label)))
        (when variant
          (+ (upascal--line-col-at (treesit-node-start variant))
             upascal-indent-offset)))
       ((and label (> pos (treesit-node-end label)))
        (+ (upascal--line-col-at (treesit-node-start label))
           upascal-indent-offset)))))

   ((equal type "declVariant")
    (when (<= pos start)
      (let ((class (upascal--find-ancestor node '("declClass" "declIntf"))))
        (when class
          (+ (upascal--line-col-at (treesit-node-start class))
             upascal-indent-offset)))))

   ;; Exception handlers.
   ((equal type "exceptionHandler")
    (let* ((body (treesit-node-child-by-field-name node "body"))
           (try (upascal--find-ancestor node '("try"))))
      (if (and body (>= pos (treesit-node-start body)))
          (+ (upascal--line-col-at (treesit-node-start node))
             upascal-indent-offset)
        (if try
            (+ (upascal--line-col-at (treesit-node-start try))
               upascal-indent-offset)
          (+ (upascal--line-col-at (treesit-node-start node))
             upascal-indent-offset)))))

   ((equal type "exceptionElse")
    (when (> pos start)
      (let ((try (upascal--find-ancestor node '("try"))))
        (when try
          (+ (upascal--line-col-at (treesit-node-start try))
             upascal-indent-offset)))))

   ;; Block-like containers.
   ((equal type "try")
    (when (> pos start)
      (+ (upascal--line-col-at start) upascal-indent-offset)))

   ((equal type "repeat")
    (when (> pos start)
      (let* ((until (upascal--first-child-of-type node "kUntil"))
             (in-condition (and until
                                (>= pos (treesit-node-start until)))))
        (+ (upascal--line-col-at start)
           (if in-condition
               upascal-indent-continuation-offset
             upascal-indent-offset)))))

   ((equal type "case")
    (when (> pos start)
      (+ (upascal--line-col-at start) upascal-indent-offset)))

   ((equal type "block")
    (when (> pos start)
      (+ (upascal--line-col-at start) upascal-indent-offset)))

   ((equal type "asm")
    (when (> pos start)
      (+ (upascal--line-col-at start)
         (if upascal-indent-asm upascal-indent-offset 0))))

   ;; Class and interface bodies.
   ((equal type "declSection")
    (when (> pos start)
      (+ (upascal--line-col-at start) upascal-indent-offset)))

   ((member type '("declClass" "declIntf" "declHelper"))
    (when (> pos start)
      (+ (upascal--line-col-at start) upascal-indent-offset)))

   ;; Declaration sections.
   ((member type upascal--section-nodes)
    (cond
     ((= pos start)
      (upascal--scope-indent-for-section node))
     ((> pos start)
      (+ (upascal--line-col-at start) upascal-indent-offset))))

   ;; Procedure and function headers.
   ((equal type "declProc")
    (cond
     ((= pos start)
      (upascal--indent-for-declproc node))
     ((< start line-beg)
      (+ (upascal--line-col-at start)
         upascal-indent-continuation-offset))))

   ;; Control-flow statements.
   ((member type upascal--control-nodes)
    (when (> pos start)
      (if (cl-some (lambda (field)
                     (upascal--pos-in-field-p node field pos))
                   upascal--body-fields)
          (+ (upascal--line-col-at start) upascal-indent-offset)
        (+ (upascal--line-col-at start)
           upascal-indent-continuation-offset))))

   ;; Unit sections.
   ((member type '("initialization" "finalization"))
    (when (> pos start)
      (+ (upascal--line-col-at start) upascal-indent-offset)))

   ((member type '("unit" "program" "library" "interface"
                   "implementation"))
    (when (= pos start)
      0))

   ;; Continuation lines of expressions and declarations.
   ((and (< start line-beg)
         (member type upascal--continuation-anchor-nodes))
    (let ((line-col (upascal--line-col-at start))
          (col (save-excursion
                 (goto-char start)
                 (current-column))))
      (if (> col line-col)
          col
        (+ line-col upascal-indent-continuation-offset))))))

(defun upascal--indent-general (leaf pos line-beg)
  "Compute indentation for POS using LEAF and its ancestors.
LINE-BEG is the beginning of the line being indented."
  (let ((node leaf)
        (result nil))
    (while (and node (not result))
      (let* ((type (treesit-node-type node))
             (start (treesit-node-start node)))
        (setq result (upascal--indent-ancestor
                      node type start pos line-beg)))
      (setq node (upascal--node-parent node)))
    (or result 0)))

(defun upascal--compute-indent (pos line-beg)
  "Return the indentation column for the line starting at POS.
LINE-BEG is the beginning of that line."
  (let* ((leaf (treesit-node-at pos 'pascal))
         (type (upascal--node-type leaf))
         (type-symbol (and type (intern type))))
    (cond
     ((null leaf) 0)
     ((member type-symbol upascal--closing-keyword-nodes)
      (upascal--indent-for-closing-keyword leaf type))
     ((equal type "kBegin")
      (upascal--indent-for-begin leaf))
     ((member type-symbol upascal--visibility-nodes)
      (upascal--indent-for-visibility leaf))
     ((member type '(")" "]"))
      (or (upascal--indent-for-closing-delimiter leaf)
          (upascal--indent-general leaf pos line-beg)))
     (t (upascal--indent-general leaf pos line-beg)))))

;;; Indentation commands

(defun upascal-indent-line ()
  "Indent the current line according to Pascal syntax."
  (interactive)
  (if (not (and (fboundp 'treesit-language-available-p)
                (treesit-language-available-p 'pascal)))
      (indent-relative)
    (let ((column
           (save-excursion
             (beginning-of-line)
             (skip-chars-forward " \t")
             (if (eolp)
                 0
               (upascal--compute-indent (point) (line-beginning-position))))))
      (indent-line-to column))))

(defun upascal-indent-region (beg end)
  "Indent every line from BEG to END."
  (interactive "r")
  (let* ((beg (save-excursion (goto-char beg) (line-beginning-position)))
         (last-line (line-number-at-pos end)))
    (save-excursion
      (goto-char beg)
      (while (and (not (eobp))
                  (<= (line-number-at-pos) last-line))
        (upascal-indent-line)
        (forward-line 1)))))

;;;###autoload
(defun upascal-indent-buffer ()
  "Indent the whole buffer."
  (interactive)
  (upascal-indent-region (point-min) (point-max)))

;;; Built-in formatting helpers

(defvar upascal--keyword-query nil
  "Cached tree-sitter query matching keyword and constant nodes.")

(defun upascal--get-keyword-query ()
  "Return the compiled keyword-case query."
  (unless upascal--keyword-query
    (setq upascal--keyword-query
          (treesit-query-compile
           'pascal
           `(([,@(mapcar #'list
                         (append upascal--keyword-nodes
                                 upascal--constant-nodes))]
              @kw)))))
  upascal--keyword-query)

(defun upascal--apply-keyword-case (beg end)
  "Apply `upascal-format-keyword-case' to keywords between BEG and END."
  (unless (eq upascal-format-keyword-case 'leave)
    (let* ((root (upascal--parser-root))
           (query (upascal--get-keyword-query))
           (nodes (mapcar #'cdr
                          (treesit-query-capture root query beg end)))
           (sorted (sort nodes
                         (lambda (a b)
                           (> (treesit-node-start a)
                              (treesit-node-start b))))))
      (dolist (node sorted)
        (let* ((start (treesit-node-start node))
               (finish (treesit-node-end node))
               (word (buffer-substring-no-properties start finish))
               (new (pcase upascal-format-keyword-case
                      ('lower (downcase word))
                      ('upper (upcase word))
                      ('capitalize (capitalize word))
                      (_ word))))
          (when (and (/= start finish)
                     (not (string= word new)))
            (goto-char start)
            (delete-region start finish)
            (insert new)))))))

(defun upascal--align-comments (beg end)
  "Align trailing line comments between BEG and END."
  (let* ((root (upascal--parser-root))
         (query (treesit-query-compile 'pascal '((comment) @c)))
         (nodes (mapcar #'cdr
                        (treesit-query-capture root query beg end)))
         (entries nil))
    (dolist (node nodes)
      (let ((start (treesit-node-start node))
            (finish (treesit-node-end node)))
        (when (and (string-prefix-p "//"
                                    (buffer-substring-no-properties
                                     start (min finish (+ start 2))))
                   (<= start end))
          (save-excursion
            (goto-char start)
            (skip-chars-backward " \t" (line-beginning-position))
            (let ((code-end (point)))
              (when (> code-end (line-beginning-position))
                (push (list (line-number-at-pos start)
                            (copy-marker code-end)
                            (copy-marker start)
                            (current-column))
                      entries)))))))
    (setq entries (sort entries (lambda (a b) (< (car a) (car b)))))
    (let ((groups nil)
          (current nil))
      (dolist (entry entries)
        (let ((line (car entry)))
          (if (and current (= line (1+ (caar current))))
              (push entry current)
            (when current (push (nreverse current) groups))
            (setq current (list entry)))))
      (when current (push (nreverse current) groups))
      (dolist (group groups)
        (let* ((max-code (apply #'max (mapcar #'cadddr group)))
               (minimum (if (integerp upascal-format-align-comments)
                            upascal-format-align-comments
                          0))
               (target (max minimum (+ max-code 2))))
          (dolist (entry (reverse group))
            (let ((code-end (marker-position (nth 1 entry)))
                  (comment-start (marker-position (nth 2 entry))))
              (when (and code-end comment-start
                         (< code-end comment-start))
                (goto-char code-end)
                (delete-region code-end comment-start)
                (let ((indent-tabs-mode nil))
                  (indent-to target)))))))
      (dolist (entry entries)
        (set-marker (nth 1 entry) nil)
        (set-marker (nth 2 entry) nil)))))

(defun upascal--format-builtin (beg end)
  "Format BEG to END with the built-in formatter."
  (upascal-indent-region beg end)
  (when upascal-format-trim-trailing-whitespace
    (delete-trailing-whitespace beg end))
  (upascal--apply-keyword-case (marker-position beg) (marker-position end))
  (when upascal-format-align-comments
    (upascal--align-comments (marker-position beg) (marker-position end))))

;;; ptop integration

(defun upascal--ptop-format-region (beg end)
  "Format BEG to END using ptop."
  (let* ((begin (marker-position beg))
         (finish (marker-position end))
         (content (buffer-substring-no-properties begin finish))
         (tmpdir (make-temp-file "upascal-ptop-" t))
         (infile (expand-file-name "input.pas" tmpdir))
         (outfile (expand-file-name "output.pas" tmpdir))
         (executable (upascal--ptop-program-name upascal-ptop-program))
         (config (and upascal-ptop-config-file
                      (expand-file-name upascal-ptop-config-file)))
         (args (append (if config
                           (list "-c" config)
                         (list "-i" (number-to-string upascal-indent-offset)))
                       upascal-ptop-options
                       (list infile outfile))))
    (unless (and (stringp executable) (file-executable-p executable))
      (delete-directory tmpdir t)
      (user-error "ptop not found; set `upascal-ptop-program'"))
    (unwind-protect
        (progn
          (let ((coding-system-for-write 'utf-8))
            (with-temp-file infile
              (insert content)))
          (with-temp-buffer
            (let ((status (apply #'call-process executable nil t nil args)))
              (unless (eq status 0)
                (user-error "ptop failed: %s"
                            (string-trim (buffer-string))))))
          (let ((result (upascal--read-file outfile)))
            (unless result
              (user-error "ptop produced no output"))
            (let ((inhibit-read-only t))
              (save-excursion
                (goto-char begin)
                (delete-region begin finish)
                (insert result)))))
      (delete-directory tmpdir t))))

;;; User commands

;;;###autoload
(defun upascal-format-region (beg end)
  "Format Pascal code from BEG to END.
The formatter is selected by `upascal-format-backend'."
  (interactive "r")
  (let ((begin (copy-marker beg))
        (finish (copy-marker end t)))
    (unwind-protect
        (if (eq upascal-format-backend 'ptop)
            (upascal--ptop-format-region begin finish)
          (upascal--format-builtin begin finish))
      (set-marker begin nil)
      (set-marker finish nil))))

;;;###autoload
(defun upascal-format-buffer ()
  "Format the whole buffer."
  (interactive)
  (upascal-format-region (point-min) (point-max)))

;;;###autoload
(defun upascal-ptop-format-buffer ()
  "Format the whole buffer with ptop."
  (interactive)
  (let ((upascal-format-backend 'ptop))
    (upascal-format-buffer)))

(defun upascal-ptop-format-region (beg end)
  "Format BEG to END with ptop."
  (interactive "r")
  (let ((upascal-format-backend 'ptop))
    (upascal-format-region beg end)))

(provide 'upascal-format)

;;; upascal-format.el ends here
