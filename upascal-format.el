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

(defcustom upascal-format-keyword-case nil
  "Case policy for Pascal keywords when formatting.
nil keeps the source spelling, `lower' and `upper' convert the whole
word, `capitalize' makes the first letter uppercase."
  :group 'upascal
  :type '(choice (const :tag "Leave unchanged" nil)
                 (const lower) (const upper) (const capitalize)))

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

(defcustom upascal-format-space-around-operators 'keep
  "Spacing policy around binary operators.
`keep' puts one space around binary operators; `remove' removes
whitespace around symbolic operators on the same line (word operators
keep one separating space); nil leaves operator spacing unchanged.
Unary operators such as `-X' and pointers or dereferences are left
unchanged; the unary `not' keyword gets a space after it."
  :group 'upascal
  :type '(choice (const :tag "Keep spaces" keep)
                 (const :tag "Remove spaces" remove)
                 (const :tag "Leave unchanged" nil)))

(defcustom upascal-format-space-before-routine-args 'keep
  "Spacing policy between a routine name and its argument list.
`keep' puts one space before a non-empty argument list (`Foo (A, B)',
`procedure Bar (X: Integer)'); `remove' removes whitespace before the
opening parenthesis (`Foo(A, B)'); nil leaves the spacing unchanged.
Empty lists always stay without a space: `Foo ()' becomes `Foo()'."
  :group 'upascal
  :type '(choice (const :tag "Keep spaces" keep)
                 (const :tag "Remove spaces" remove)
                 (const :tag "Leave unchanged" nil)))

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

(defcustom upascal-builtin-types
  '("Boolean" "Integer" "Cardinal" "Byte" "Word" "ShortInt" "SmallInt"
    "LongInt" "LongWord" "Int64" "QWord" "NativeInt" "NativeUInt"
    "SizeInt" "SizeUInt" "PtrInt" "PtrUInt" "Int8" "Int16" "Int32"
    "UInt8" "UInt16" "UInt32" "UInt64" "Single" "Double" "Extended"
    "Currency" "Comp" "Real" "Float32" "Float64" "Char" "AnsiChar"
    "WideChar" "UnicodeChar" "String" "AnsiString" "WideString"
    "UnicodeString" "ShortString" "RawByteString" "UTF8String"
    "PChar" "PAnsiChar" "PWideChar" "Pointer" "TObject" "TClass"
    "Exception" "TArray" "TBytes" "Variant" "OleVariant" "TPoint"
    "TRect")
  "Built-in Pascal type names highlighted when unfontified."
  :group 'upascal
  :type '(repeat string))

(defcustom upascal-builtin-functions
  '("WriteLn" "Write" "ReadLn" "Read" "Inc" "Dec" "Length" "SetLength"
    "Copy" "Delete" "Insert" "Pos" "High" "Low" "Ord" "Chr" "Succ"
    "Pred" "Assigned" "FreeAndNil" "SizeOf" "TypeInfo" "Abs" "Sqr"
    "Sqrt" "Sin" "Cos" "Tan" "Round" "Trunc" "Int" "Frac" "Max" "Min"
    "Exit" "Break" "Continue" "Assert" "New" "Dispose" "FillChar"
    "Move" "CompareStr" "CompareText" "LowerCase" "UpperCase" "Trim"
    "Format" "IntToStr" "StrToInt" "StrToIntDef" "FloatToStr"
    "StrToFloat" "SameText" "AnsiCompareText" "Include" "Exclude")
  "Built-in Pascal routine names highlighted when unfontified."
  :group 'upascal
  :type '(repeat string))

(defcustom upascal-format-identifier-policies
  '((unit . nil)
    (type . nil)
    (constant . nil)
    (enum-value . camel-case)
    (variable . nil)
    (parameter . nil)
    (property . nil)
    (routine . nil)
    (other . nil))
  "Alist mapping identifier categories to capitalization policies.

Categories:
- `unit': unit, program and library names;
- `type': type names, type references and generic type parameters;
- `constant': constant declarations;
- `enum-value': enumeration values (default `camel-case');
- `variable': variables, fields and implicit variables such as Result;
- `parameter': routine and property parameters;
- `property': property names;
- `routine': procedures, functions and methods, including calls;
- `other': identifiers that could not be classified.

Policies:
- nil: keep the word unchanged;
- `lower': lowercase the whole word;
- `upper': uppercase the whole word;
- `capitalize': uppercase the first letter and lowercase the rest;
- `camel-case': lowercase the first letter of a mixed-case word
  (`DoWork' to `doWork'); all-uppercase words are lowercased completely
  (`MYWORDS' to `mywords', `X' to `x');
- `pascal-case': uppercase the first letter while keeping the rest.

For example:

  (setq upascal-format-identifier-policies
        \\='((type . pascal-case)
          (routine . camel-case)
          (variable . camel-case)
          (parameter . camel-case)
          (property . camel-case)
          (constant . upper)
          (enum-value . camel-case)))"
  :group 'upascal
  :type '(alist :key-type
                (choice (const unit) (const type) (const constant)
                        (const enum-value) (const variable)
                        (const parameter) (const property)
                        (const routine) (const other))
                :value-type
                (choice (const :tag "Leave unchanged" nil)
                        (const lower) (const upper) (const capitalize)
                        (const camel-case) (const pascal-case))))

(defconst upascal--identifier-implicit-variables
  '("result" "self")
  "Lowercase names of implicit Pascal variables.")

(defconst upascal--identifier-declaration-query
  '((declType) @type
    (genericArg) @type
    (declVar) @variable
    (declField) @variable
    (exceptionHandler) @variable
    (recInitializerField) @variable
    (declConst) @constant
    (declEnumValue) @enum-value
    (declArg) @parameter
    (declProp) @property
    (declProc) @routine
    (moduleName) @unit)
  "Query capturing declaration nodes for identifier classification.")

(defconst upascal--identifier-strong-query
  '((exprCall entity: (identifier) @routine)
    (exprCall entity: (exprDot rhs: (identifier) @routine))
    (exprCall entity: (exprTpl entity: (identifier) @routine))
    (exprCall entity: (inherited _ (identifier) @routine))
    (statement (identifier) @routine)
    (statement (exprDot rhs: (identifier) @routine))
    (statement (exprTpl entity: (identifier) @routine))
    (inherited _ (identifier) @routine)
    (exprBinary operator: (kIs) rhs: (identifier) @type)
    (exprBinary operator: (kAs) rhs: (identifier) @type)
    (exprDot lhs: (exprTpl entity: (identifier) @type))
    (exprTpl args: (identifier) @type))
  "Query capturing identifiers with unambiguous syntactic categories.")

(defconst upascal--identifier-weak-query
  '((assignment lhs: (identifier) @variable)
    (with entity: (identifier) @variable)
    (exprSubscript entity: (identifier) @variable)
    (declProp (kRead) getter: (identifier) @routine)
    (declProp (kWrite) setter: (identifier) @routine))
  "Query capturing identifiers with fallback syntactic categories.")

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
  (when upascal-format-keyword-case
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

;;; Identifier capitalization

(defvar upascal--identifier-query nil
  "Cached query matching every identifier node.")

(defun upascal--get-identifier-query ()
  "Return the compiled query matching every identifier node."
  (unless upascal--identifier-query
    (setq upascal--identifier-query
          (treesit-query-compile 'pascal '((identifier) @id))))
  upascal--identifier-query)

(defun upascal--first-letter-index (word)
  "Return the index of the first ASCII letter in WORD, or nil."
  (let ((index 0)
        (length (length word))
        (found nil))
    (while (and (< index length) (not found))
      (let ((char (aref word index)))
        (when (or (and (>= char ?a) (<= char ?z))
                  (and (>= char ?A) (<= char ?Z)))
          (setq found index)))
      (setq index (1+ index)))
    found))

(defun upascal--mixed-case-word-p (word)
  "Return non-nil when WORD contains both lowercase and uppercase letters."
  (let (lower upper)
    (dotimes (index (length word))
      (let ((char (aref word index)))
        (cond
         ((and (>= char ?a) (<= char ?z)) (setq lower t))
         ((and (>= char ?A) (<= char ?Z)) (setq upper t)))))
    (and lower upper)))

(defun upascal--all-upper-word-p (word)
  "Return non-nil when WORD has at least one letter and no lowercase letters."
  (let (upper lower)
    (dotimes (index (length word))
      (let ((char (aref word index)))
        (cond
         ((and (>= char ?a) (<= char ?z)) (setq lower t))
         ((and (>= char ?A) (<= char ?Z)) (setq upper t)))))
    (and upper (not lower))))

(defun upascal--replace-letter-case (word index upper)
  "Replace the letter at INDEX in WORD with its upper or lower form."
  (concat (substring word 0 index)
          (funcall (if upper #'upcase #'downcase)
                   (substring word index (1+ index)))
          (substring word (1+ index))))

(defun upascal--apply-identifier-policy (word policy)
  "Apply capitalization POLICY to identifier WORD."
  (pcase policy
    ((pred null) word)
    ('lower (downcase word))
    ('upper (upcase word))
    ('capitalize
     (let ((index (upascal--first-letter-index word)))
       (if index
           (concat (substring word 0 index)
                   (upcase (substring word index (1+ index)))
                   (downcase (substring word (1+ index))))
         word)))
    ('camel-case
     (cond
      ((upascal--all-upper-word-p word)
       (downcase word))
      ((upascal--mixed-case-word-p word)
       (let ((index (upascal--first-letter-index word)))
         (if (and index
                  (let ((char (aref word index)))
                    (and (>= char ?A) (<= char ?Z))))
             (upascal--replace-letter-case word index nil)
           word)))
      (t word)))
    ('pascal-case
     (let ((index (upascal--first-letter-index word)))
       (if (and index
                (let ((char (aref word index)))
                  (and (>= char ?a) (<= char ?z))))
           (upascal--replace-letter-case word index t)
         word)))
    (_ word)))

(defun upascal--identifier-policy-for (category)
  "Return the configured policy for identifier CATEGORY."
  (or (cdr (assq category upascal-format-identifier-policies))
      (cdr (assq 'other upascal-format-identifier-policies))))

(defun upascal--identifier-policies-active-p ()
  "Return non-nil when at least one identifier policy is non-nil."
  (cl-some (lambda (entry)
             (upascal--identifier-policy-for (car entry)))
           upascal-format-identifier-policies))

(defun upascal--field-children (node field)
  "Return all direct children of NODE that have FIELD."
  (let (result)
    (dotimes (index (treesit-node-child-count node))
      (when (equal (treesit-node-field-name-for-child node index) field)
        (push (treesit-node-child node index) result)))
    (nreverse result)))

(defun upascal--identifier-nodes-in (node)
  "Return all identifier descendants of NODE, including NODE itself."
  (cond
   ((equal (treesit-node-type node) "identifier") (list node))
   ((> (treesit-node-child-count node) 0)
    (cl-mapcan #'upascal--identifier-nodes-in
               (treesit-node-children node)))
   (t nil)))

(defun upascal--proc-name-identifiers (node category)
  "Return (IDENTIFIER . CATEGORY) entries for procedure name NODE.
CATEGORY applies to the routine name itself; qualifier parts of a
dotted name are returned as types."
  (pcase (treesit-node-type node)
    ("identifier" (list (cons node category)))
    ("genericTpl"
     (let ((entity (treesit-node-child-by-field-name node "entity")))
       (when entity
         (upascal--proc-name-identifiers entity category))))
    ("genericDot"
     (let ((lhs (treesit-node-child-by-field-name node "lhs"))
           (rhs (treesit-node-child-by-field-name node "rhs")))
       (append (when lhs (upascal--proc-name-identifiers lhs 'type))
               (when rhs (upascal--proc-name-identifiers rhs category)))))
    (_ (mapcar (lambda (identifier) (cons identifier category))
               (upascal--identifier-nodes-in node)))))

(defun upascal--declaration-entries (node capture)
  "Return (IDENTIFIER . CATEGORY) entries for declaration NODE.
CAPTURE is the category symbol from the declaration query."
  (pcase capture
    ('routine
     (cl-mapcan (lambda (name)
                  (upascal--proc-name-identifiers name 'routine))
                (upascal--field-children node "name")))
    ('unit
     (mapcar (lambda (identifier) (cons identifier 'unit))
             (upascal--identifier-nodes-in node)))
    ((or 'type 'variable 'constant 'enum-value 'parameter 'property)
     (let ((field (if (equal (treesit-node-type node) "exceptionHandler")
                      "variable"
                    "name")))
       (cl-mapcan (lambda (name)
                    (mapcar (lambda (identifier) (cons identifier capture))
                            (upascal--identifier-nodes-in name)))
                  (upascal--field-children node field))))))

(defun upascal--in-type-reference-p (node)
  "Return non-nil when NODE is inside a type reference."
  (let ((current (treesit-node-parent node))
        (found nil))
    (while (and current (not found))
      (when (member (treesit-node-type current)
                    '("typeref" "typerefDot" "typerefTpl" "typerefPtr"
                      "typerefArgs"))
        (setq found t))
      (setq current (treesit-node-parent current)))
    found))

(defun upascal--identifier-maps (root)
  "Build identifier classification maps from tree-sitter ROOT.
Return a list of DECL-MAP, SYMBOLS, STRONG, WEAK, TYPES and FUNCTIONS."
  (let ((decl-map (make-hash-table :test 'eql))
        (symbols (make-hash-table :test 'equal))
        (strong (make-hash-table :test 'eql))
        (weak (make-hash-table :test 'eql))
        (types (make-hash-table :test 'equal))
        (functions (make-hash-table :test 'equal)))
    (dolist (name upascal-builtin-types)
      (puthash (downcase name) t types))
    (dolist (name upascal-builtin-functions)
      (puthash (downcase name) t functions))
    (cl-flet ((record-declaration (node category)
                (puthash (treesit-node-start node) category decl-map)
                (let* ((word (downcase (treesit-node-text node t)))
                       (current (gethash word symbols 'missing)))
                  (cond
                   ((eq current 'missing)
                    (puthash word category symbols))
                   ((not (eq current category))
                    (puthash word 'ambiguous symbols))))))
      (dolist (capture (treesit-query-capture
                        root upascal--identifier-declaration-query))
        (pcase-let ((`(,kind . ,node) capture))
          (dolist (entry (upascal--declaration-entries node kind))
            (record-declaration (car entry) (cdr entry)))))
      (dolist (capture (treesit-query-capture
                        root upascal--identifier-strong-query))
        (puthash (treesit-node-start (cdr capture)) (car capture) strong))
      (dolist (capture (treesit-query-capture
                        root upascal--identifier-weak-query))
        (puthash (treesit-node-start (cdr capture)) (car capture) weak)))
    (list decl-map symbols strong weak types functions)))

(defun upascal--identifier-category (node maps)
  "Return the category symbol for identifier NODE using MAPS."
  (let* ((decl-map (nth 0 maps))
         (symbols (nth 1 maps))
         (strong (nth 2 maps))
         (weak (nth 3 maps))
         (types (nth 4 maps))
         (functions (nth 5 maps))
         (start (treesit-node-start node))
         (word (downcase (treesit-node-text node t))))
    (or (gethash start decl-map)
        (and (upascal--in-type-reference-p node) 'type)
        (gethash start strong)
        (let ((category (gethash word symbols 'missing)))
          (and (not (memq category '(missing ambiguous))) category))
        (gethash start weak)
        (cond
         ((member word upascal--identifier-implicit-variables) 'variable)
         ((gethash word types) 'type)
         ((gethash word functions) 'routine)
         (t nil))
        'other)))

(defun upascal--apply-identifier-case (beg end)
  "Apply `upascal-format-identifier-policies' between BEG and END."
  (when (upascal--identifier-policies-active-p)
    (let* ((root (upascal--parser-root))
           (maps (upascal--identifier-maps root))
           (query (upascal--get-identifier-query))
           (nodes (mapcar #'cdr
                          (treesit-query-capture root query beg end)))
           (changes nil))
      (dolist (node nodes)
        (let ((start (treesit-node-start node))
              (finish (treesit-node-end node)))
          (when (and (>= start beg) (<= finish end))
            (let* ((category (upascal--identifier-category node maps))
                   (policy (upascal--identifier-policy-for category)))
              (when policy
                (let* ((word (buffer-substring-no-properties start finish))
                       (new (upascal--apply-identifier-policy word policy)))
                  (when (and (/= start finish) (not (string= word new)))
                    (push (list start finish new) changes))))))))
      (dolist (change (sort changes (lambda (a b) (> (car a) (car b)))))
        (goto-char (nth 0 change))
        (delete-region (nth 0 change) (nth 1 change))
        (insert (nth 2 change))))))

;;;###autoload
(defun upascal-format-identifiers-region (beg end)
  "Apply identifier capitalization policies between BEG and END."
  (interactive "r")
  (upascal--apply-identifier-case beg end))

;;;###autoload
(defun upascal-format-identifiers-buffer ()
  "Apply identifier capitalization policies to the whole buffer."
  (interactive)
  (upascal--apply-identifier-case (point-min) (point-max)))

;;; Spacing normalization

(defconst upascal--spacing-operator-nodes
  '(kAssign kAssignAdd kAssignSub kAssignMul kAssignDiv
    kEq kNeq kLt kLte kGt kGte
    kAdd kSub kMul kFdiv
    kAnd kOr kXor kDiv kMod kShl kShr kIn kIs kAs kNot)
  "Operator node types handled by spacing normalization.")

(defconst upascal--spacing-routine-query
  '(((exprCall) @call)
    ((declProc) @decl))
  "Query capturing calls and routine declarations for paren spacing.")

(defvar upascal--spacing-operator-query nil
  "Cached query matching operator nodes.")

(defun upascal--get-spacing-operator-query ()
  "Return the compiled operator spacing query."
  (unless upascal--spacing-operator-query
    (setq upascal--spacing-operator-query
          (treesit-query-compile
           'pascal
           `(([,@(mapcar #'list upascal--spacing-operator-nodes)]
              @operator)))))
  upascal--spacing-operator-query)

(defun upascal--spacing-edit-before (pos)
  "Return an edit ensuring one space before POS, or nil."
  (save-excursion
    (goto-char pos)
    (let* ((line-beg (line-beginning-position))
           (end pos))
      (skip-chars-backward " \t")
      (let ((beg (point)))
        (when (> beg line-beg)
          (let ((prev (char-before beg)))
            (unless (memq prev '(?\( ?\[))
              (unless (and (= (- end beg) 1)
                           (eq (char-after beg) ?\s))
                (list beg end " ")))))))))

(defun upascal--spacing-edit-after (pos)
  "Return an edit ensuring one space after POS, or nil."
  (save-excursion
    (goto-char pos)
    (let* ((line-end (line-end-position))
           (beg pos))
      (skip-chars-forward " \t" line-end)
      (let ((end (point)))
        (if (= end line-end)
            (when (> end beg) (list beg end ""))
          (unless (and (= (- end beg) 1)
                       (eq (char-after beg) ?\s))
            (list beg end " ")))))))

(defun upascal--spacing-edit-remove-before (pos)
  "Return an edit removing spaces immediately before POS on the same line."
  (save-excursion
    (goto-char pos)
    (let* ((line-beg (line-beginning-position))
           (end pos))
      (skip-chars-backward " \t")
      (let ((beg (point)))
        (when (and (> beg line-beg) (< beg end))
          (list beg end ""))))))

(defun upascal--spacing-edit-remove-after (pos)
  "Return an edit removing spaces immediately after POS on the same line."
  (save-excursion
    (goto-char pos)
    (let ((line-end (line-end-position))
          (beg pos))
      (skip-chars-forward " \t" line-end)
      (let ((end (point)))
        (when (< beg end)
          (list beg end ""))))))

(defun upascal--spacing-symbolic-operator-p (node)
  "Return non-nil when operator NODE is a symbolic operator."
  (memq (intern (treesit-node-type node))
        '(kAssign kAssignAdd kAssignSub kAssignMul kAssignDiv
          kEq kNeq kLt kLte kGt kGte kAdd kSub kMul kFdiv)))

(defun upascal--spacing-gap-edit (left-end right-start desired)
  "Return an edit replacing the gap between LEFT-END and RIGHT-START.
DESIRED is the replacement string.  Return nil when the gap contains
anything except spaces and tabs."
  (when (and left-end right-start (<= left-end right-start))
    (let ((gap (buffer-substring-no-properties left-end right-start)))
      (when (string-match-p "\\`[ \t]*\\'" gap)
        (unless (equal gap desired)
          (list left-end right-start desired))))))

(defun upascal--spacing-operator-kind (node)
  "Return the spacing kind for operator NODE.
The result is `binary', `unary-not' or nil when NODE should be left
alone."
  (let* ((type (treesit-node-type node))
         (parent (treesit-node-parent node))
         (parent-type (and parent (treesit-node-type parent))))
    (cond
     ((equal type "kNot") 'unary-not)
     ((member type '("kAdd" "kSub"))
      (unless (equal parent-type "exprUnary") 'binary))
     ((member type '("kLt" "kGt"))
      (when (equal parent-type "exprBinary") 'binary))
     (t 'binary))))

(defun upascal--spacing-call-paren-node (node)
  "Return the opening parenthesis child of call NODE, or nil."
  (cl-loop for child in (treesit-node-children node)
           when (equal (treesit-node-type child) "(")
           return child))

(defun upascal--spacing-routine-desired (nonempty)
  "Return the desired gap before a routine argument list.
NONEMPTY is non-nil when the argument list has entries."
  (pcase upascal-format-space-before-routine-args
    ('keep (if nonempty " " ""))
    ('remove "")
    (_ nil)))

(defun upascal--spacing-routine-edit (node kind beg end)
  "Return a spacing edit for routine NODE of KIND within BEG and END."
  (pcase kind
    ('call
     (let* ((entity (treesit-node-child-by-field-name node "entity"))
            (args (treesit-node-child-by-field-name node "args"))
            (open (upascal--spacing-call-paren-node node))
            (desired (upascal--spacing-routine-desired
                      (and args (> (treesit-node-child-count args t) 0)))))
       (when (and entity open desired)
         (let ((left (treesit-node-end entity))
               (right (treesit-node-start open)))
           (when (and (>= left beg) (<= right end))
             (upascal--spacing-gap-edit left right desired))))))
    ('decl
     (let* ((name (treesit-node-child-by-field-name node "name"))
            (args (treesit-node-child-by-field-name node "args"))
            (desired (upascal--spacing-routine-desired
                      (and args (> (treesit-node-child-count args t) 0)))))
       (when (and name args desired)
         (let ((left (treesit-node-end name))
               (right (treesit-node-start args)))
           (when (and (>= left beg) (<= right end))
             (upascal--spacing-gap-edit left right desired))))))))

(defun upascal--apply-spacing-edits (edits)
  "Apply spacing EDITS in reverse position order."
  (dolist (edit (sort edits (lambda (a b) (> (car a) (car b)))))
    (goto-char (car edit))
    (delete-region (car edit) (nth 1 edit))
    (insert (nth 2 edit))))

(defun upascal--apply-spacing (beg end)
  "Normalize spacing between BEG and END."
  (when (or upascal-format-space-around-operators
            upascal-format-space-before-routine-args)
    (let ((edits nil)
          (root (upascal--parser-root))
          (policy upascal-format-space-around-operators))
      (when policy
        (dolist (capture (treesit-query-capture
                          root (upascal--get-spacing-operator-query)
                          beg end))
          (let* ((node (cdr capture))
                 (start (treesit-node-start node))
                 (finish (treesit-node-end node)))
            (when (and (>= start beg) (<= finish end))
              (pcase (upascal--spacing-operator-kind node)
                ('binary
                 (if (and (eq policy 'remove)
                          (upascal--spacing-symbolic-operator-p node))
                     (progn
                       (when-let* ((edit
                                    (upascal--spacing-edit-remove-before start)))
                         (push edit edits))
                       (when-let* ((edit
                                    (upascal--spacing-edit-remove-after finish)))
                         (push edit edits)))
                   (when-let* ((edit (upascal--spacing-edit-before start)))
                     (push edit edits))
                   (when-let* ((edit (upascal--spacing-edit-after finish)))
                     (push edit edits))))
                ('unary-not
                 ;; A word operator always needs a separating space.
                 (when-let* ((edit (upascal--spacing-edit-before start)))
                   (push edit edits))
                 (when-let* ((edit (upascal--spacing-edit-after finish)))
                   (push edit edits))))))))
      (when upascal-format-space-before-routine-args
        (dolist (capture (treesit-query-capture
                          root upascal--spacing-routine-query beg end))
          (let* ((kind (car capture))
                 (node (cdr capture))
                 (spacing-kind (if (eq kind 'call) 'call 'decl)))
            (when-let* ((edit (upascal--spacing-routine-edit
                               node spacing-kind beg end)))
              (push edit edits)))))
      (when edits
        (upascal--apply-spacing-edits edits)))))

;;;###autoload
(defun upascal-format-spacing-region (beg end)
  "Normalize operator and routine argument spacing between BEG and END."
  (interactive "r")
  (upascal--apply-spacing beg end))

;;;###autoload
(defun upascal-format-spacing-buffer ()
  "Normalize operator and routine argument spacing in the whole buffer."
  (interactive)
  (upascal--apply-spacing (point-min) (point-max)))

(defun upascal--format-builtin (beg end)
  "Format BEG to END with the built-in formatter."
  (upascal-indent-region beg end)
  (when upascal-format-trim-trailing-whitespace
    (delete-trailing-whitespace beg end))
  (upascal--apply-keyword-case (marker-position beg) (marker-position end))
  (when (upascal--identifier-policies-active-p)
    (upascal--apply-identifier-case (marker-position beg)
                                    (marker-position end)))
  (upascal--apply-spacing (marker-position beg) (marker-position end))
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
