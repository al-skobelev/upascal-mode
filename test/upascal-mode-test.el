;;; upascal-mode-test.el --- ERT tests for upascal-mode  -*- lexical-binding: t; -*-

;;; Commentary:

;; Run with:
;;   emacs --batch -L . -l test/upascal-mode-test.el \
;;         -f ert-run-tests-batch-and-exit

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'upascal-mode)

(defvar upascal-test-directory
  (file-name-directory (or load-file-name buffer-file-name
                           default-directory))
  "Directory containing the test files.")

(defun upascal-test--fixture (name)
  "Return the absolute file name of fixture NAME."
  (expand-file-name (concat "fixtures/" name) upascal-test-directory))

(defun upascal-test--with-fixture (name function)
  "Call FUNCTION in a temporary buffer visiting fixture NAME in upascal-mode."
  (with-temp-buffer
    (insert-file-contents (upascal-test--fixture name))
    (let ((indent-tabs-mode nil))
      (upascal-mode)
      (funcall function))))

(defun upascal-test--face-at (text)
  "Return the face at the first occurrence of TEXT in the current buffer."
  (goto-char (point-min))
  (search-forward text)
  (let ((pos (match-beginning 0)))
    (get-text-property pos 'face)))

(defun upascal-test--strip-indentation ()
  "Remove leading whitespace from every line of the current buffer."
  (goto-char (point-min))
  (while (re-search-forward "^[ \t]+" nil t)
    (replace-match "")))

(defun upascal-test--parse-error-count ()
  "Return the number of ERROR nodes in the current buffer's parse tree."
  (let ((root (treesit-parser-root-node (treesit-parser-create 'pascal))))
    (length (treesit-query-capture root '((ERROR) @e)))))

(ert-deftest upascal-mode-unload-and-reload ()
  (require 'upascal-mode)
  (should (featurep 'upascal-mode))
  (upascal-unload)
  (should-not (featurep 'upascal-mode))
  (should-not (featurep 'upascal-format))
  (require 'upascal-mode)
  (should (featurep 'upascal-mode))
  (should (fboundp 'upascal-format-identifiers-buffer)))

(ert-deftest upascal-mode-transient ()
  (require 'transient)
  (should (fboundp 'upascal-transient))
  (should (get 'upascal-transient 'transient--prefix))
  (should (eq (lookup-key upascal-mode-map (kbd "C-c ."))
              'upascal-transient))
  (let ((upascal-format-keyword-case nil))
    (should (eq (upascal-transient--cycle 'upascal-format-keyword-case
                                          '(nil lower upper capitalize))
                'lower))
    (should (eq upascal-format-keyword-case 'lower))))

(ert-deftest upascal-mode-menu ()
  (should (keymapp upascal-mode-menu))
  (should (keymapp (lookup-key upascal-mode-map [menu-bar pascal])))
  (should (eq (lookup-key upascal-mode-menu [Compile]) 'upascal-compile))
  (should (eq (lookup-key upascal-mode-menu [Run]) 'upascal-run)))

(ert-deftest upascal-mode-loads-and-parses-fixtures ()
  (skip-unless (treesit-language-available-p 'pascal))
  (upascal-test--with-fixture
   "complex.pas"
   (lambda ()
     (should (eq major-mode 'upascal-mode))
     (should (equal (upascal-test--parse-error-count) 0))))
  (upascal-test--with-fixture
   "program.pas"
   (lambda ()
     (should (equal (upascal-test--parse-error-count) 0)))))

(ert-deftest upascal-mode-requires-current-grammar-features ()
  (skip-unless (treesit-language-available-p 'pascal))
  (upascal-test--with-fixture
   "modern.pas"
   (lambda ()
     (should (equal (upascal-test--parse-error-count) 0))
     (font-lock-ensure)
     (should (eq (upascal-test--face-at "sealed\n") 'font-lock-keyword-face))
     (should (eq (upascal-test--face-at "safecall") 'font-lock-keyword-face)))))

(ert-deftest upascal-mode-font-lock-basics ()
  (skip-unless (treesit-language-available-p 'pascal))
  (upascal-test--with-fixture
   "program.pas"
   (lambda ()
     (font-lock-ensure)
     (should (eq (upascal-test--face-at "program") 'font-lock-keyword-face))
     (should (eq (upascal-test--face-at "Sample") 'font-lock-type-face))
     (should (eq (upascal-test--face-at "TMyClass") 'font-lock-type-face))
     (should (eq (upascal-test--face-at "FValue")
                 'font-lock-property-name-face))
     (should (eq (upascal-test--face-at "Integer") 'font-lock-type-face))
     (should (eq (upascal-test--face-at "WriteLn")
                 'font-lock-function-call-face))
     (should (eq (upascal-test--face-at "Exception") 'font-lock-type-face))
     (should (eq (upascal-test--face-at "{$mode")
                 'font-lock-preprocessor-face))
     (should (eq (upascal-test--face-at "10") 'font-lock-number-face))
     (should (eq (upascal-test--face-at "Hello") 'font-lock-string-face)))))

(ert-deftest upascal-mode-font-lock-complex ()
  (skip-unless (treesit-language-available-p 'pascal))
  (upascal-test--with-fixture
   "complex.pas"
   (lambda ()
     (font-lock-ensure)
     (should (eq (upascal-test--face-at "TColor") 'font-lock-type-face))
     (should (eq (upascal-test--face-at "clRed") 'font-lock-constant-face))
     (should (eq (upascal-test--face-at "DoWork")
                 'font-lock-function-name-face))
     (should (eq (upascal-test--face-at "Items")
                 'font-lock-property-name-face))
     (should (eq (upascal-test--face-at "overload")
                 'font-lock-keyword-face)))))

(ert-deftest upascal-mode-indentation-round-trip ()
  (skip-unless (treesit-language-available-p 'pascal))
  (dolist (entry '(("complex.pas" . 4) ("program.pas" . 2)))
    (let ((fixture (car entry))
          (offset (cdr entry)))
      (upascal-test--with-fixture
       fixture
       (lambda ()
         (let ((expected (buffer-string))
               (upascal-indent-offset offset))
           (upascal-test--strip-indentation)
           (upascal-indent-buffer)
           (should (string= (buffer-string) expected))))))))

(ert-deftest upascal-mode-indentation-offset-is-configurable ()
  (skip-unless (treesit-language-available-p 'pascal))
  (upascal-test--with-fixture
   "program.pas"
   (lambda ()
     (let ((upascal-indent-offset 4))
       (upascal-test--strip-indentation)
       (upascal-indent-buffer)
       (goto-char (point-min))
       (search-forward "FValue: Integer;")
       (should (= (current-indentation) 8))
       (goto-char (point-min))
       (search-forward "WriteLn(i)")
       (should (= (current-indentation) 12))))))

(ert-deftest upascal-mode-format-keyword-case-and-whitespace ()
  (skip-unless (treesit-language-available-p 'pascal))
  (with-temp-buffer
    (insert "program t;\nbegin\n  x := 1;   \n  writeln('begin');\nend.\n")
    (let ((indent-tabs-mode nil))
      (upascal-mode)
      (let ((upascal-format-keyword-case 'capitalize))
        (upascal-format-buffer))
      (let ((text (buffer-string)))
        (should (string-match-p "^Program t;" text))
        (should (string-match-p "^Begin$" text))
        (should (string-match-p "^End\\.$" text))
        (should (string-match-p "'begin'" text))
        (should-not (string-match-p "[ \t]+$" text))))))

(ert-deftest upascal-mode-format-comment-alignment ()
  (skip-unless (treesit-language-available-p 'pascal))
  (with-temp-buffer
    (insert "program t;\nbegin\n  X := 1; // one\n  LongName := 2; // two\nend.\n")
    (let ((indent-tabs-mode nil))
      (upascal-mode)
      (let ((upascal-format-align-comments t)
            (upascal-format-keyword-case nil))
        (upascal-format-buffer))
      (goto-char (point-min))
      (search-forward "// one")
      (goto-char (match-beginning 0))
      (should (= (current-column) 18))
      (goto-char (point-min))
      (search-forward "// two")
      (goto-char (match-beginning 0))
      (should (= (current-column) 18)))))

(ert-deftest upascal-mode-format-spacing-remove-policies ()
  (skip-unless (treesit-language-available-p 'pascal))
  (with-temp-buffer
    (insert "program t;\n"
            "procedure Foo (A: Integer);\n"
            "begin\n"
            "  Foo (1);\n"
            "  Foo ();\n"
            "  Foo();\n"
            "  X := A + B;\n"
            "  if A > 0 and B < 1 then\n"
            "    X := X - 1;\n"
            "end.\n")
    (let ((indent-tabs-mode nil))
      (upascal-mode)
      (let ((upascal-format-space-before-routine-args 'remove)
            (upascal-format-space-around-operators 'remove))
        (upascal-format-spacing-buffer))
      (let ((text (buffer-string)))
        (should (string-match-p "^procedure Foo(A: Integer);$" text))
        (should (string-match-p "^  Foo(1);$" text))
        (should (string-match-p "^  Foo();$" text))
        (should (string-match-p "^  X:=A\\+B;$" text))
        (should (string-match-p "^  if A>0 and B<1 then$" text))
        (should (string-match-p "^    X:=X-1;$" text))))))

(ert-deftest upascal-mode-format-spacing-nil-leaves-unchanged ()
  (skip-unless (treesit-language-available-p 'pascal))
  (with-temp-buffer
    (let ((original (concat "program t;\n"
                            "procedure Foo (A: Integer);\n"
                            "begin\n"
                            "  X := A + 1;\n"
                            "  Foo (1);\n"
                            "end.\n"))
          (indent-tabs-mode nil))
      (insert original)
      (upascal-mode)
      (let ((upascal-format-space-before-routine-args nil)
            (upascal-format-space-around-operators nil))
        (upascal-format-spacing-buffer))
      (should (string= (buffer-string) original)))))

(ert-deftest upascal-mode-identifier-policies ()
  (skip-unless (treesit-language-available-p 'pascal))
  (with-temp-buffer
    (insert "program demo;\n"
            "type\n"
            "  TColor = (ClRed, ClGreen);\n"
            "  tMyRecord = record\n"
            "    FValue: Integer;\n"
            "  end;\n"
            "  TMyClass = class\n"
            "  private\n"
            "    fData: Integer;\n"
            "  public\n"
            "    property myProperty: Integer read fData write fData;\n"
            "  end;\n"
            "const\n"
            "  maxCount = 10;\n"
            "var\n"
            "  GlobalValue: Integer;\n"
            "function GetValue(AValue: Integer): Integer;\n"
            "begin\n"
            "  Result := AValue + GlobalValue;\n"
            "  WriteLn(Result);\n"
            "end;\n"
            "begin\n"
            "end.\n")
    (let ((indent-tabs-mode nil))
      (upascal-mode)
      (let ((upascal-format-identifier-policies
             '((unit . pascal-case)
               (type . pascal-case)
               (constant . upper)
               (enum-value . camel-case)
               (variable . camel-case)
               (parameter . camel-case)
               (property . pascal-case)
               (routine . camel-case)
               (other . nil)))
            (upascal-format-keyword-case nil))
        (upascal-format-buffer))
      (let ((text (buffer-string)))
        (should (string-match-p "^program Demo;" text))
        (should (string-match-p "^  TColor = (clRed, clGreen);$" text))
        (should (string-match-p "^  TMyRecord = record$" text))
        (should (string-match-p "^    fValue: Integer;$" text))
        (should (string-match-p "^    property MyProperty: Integer read fData write fData;$" text))
        (should (string-match-p "^  MAXCOUNT = 10;$" text))
        (should (string-match-p "^  globalValue: Integer;$" text))
        (should (string-match-p "^function getValue (aValue: Integer): Integer;$" text))
        (should (string-match-p "^  result := aValue \\+ globalValue;$" text))
        (should (string-match-p "^  writeLn (result);$" text))))))

(ert-deftest upascal-mode-format-spacing ()
  (skip-unless (treesit-language-available-p 'pascal))
  (with-temp-buffer
    (insert "program t;\n"
            "type\n"
            "  TList<T> = class end;\n"
            "procedure Foo(A,B:Integer);\n"
            "var\n"
            "  X:Integer;\n"
            "  V:TList<Integer>;\n"
            "begin\n"
            "  X:=A+B*2-1;\n"
            "  X:=-1;\n"
            "  Foo(X,1);\n"
            "  Foo();\n"
            "  Foo ();\n"
            "  if X<>0 then\n"
            "    WriteLn('a+b')\n"
            "  else if not X=1 then\n"
            "    X:=X div 2;\n"
            "end.\n")
    (let ((indent-tabs-mode nil))
      (upascal-mode)
      (upascal-format-spacing-buffer)
      (let ((text (buffer-string)))
        (should (string-match-p "^  TList<T> = class end;$" text))
        (should (string-match-p "^  V:TList<Integer>;$" text))
        (should (string-match-p "^procedure Foo (A,B:Integer);$" text))
        (should (string-match-p "^  X := A \\+ B \\* 2 - 1;$" text))
        (should (string-match-p "^  X := -1;$" text))
        (should (string-match-p "^  Foo (X,1);$" text))
        (should (string-match-p "^  Foo();$" text))
        (should (string-match-p "^  if X <> 0 then$" text))
        (should (string-match-p "^    WriteLn ('a\\+b')$" text))
        (should (string-match-p "^  else if not X = 1 then$" text))
        (should (string-match-p "^    X := X div 2;$" text))))))

(ert-deftest upascal-mode-identifier-policy-functions ()
  (should (equal (upascal--apply-identifier-policy "myWord" nil) "myWord"))
  (should (equal (upascal--apply-identifier-policy "myWord" 'lower) "myword"))
  (should (equal (upascal--apply-identifier-policy "myWord" 'upper) "MYWORD"))
  (should (equal (upascal--apply-identifier-policy "myWord" 'capitalize)
                 "Myword"))
  (should (equal (upascal--apply-identifier-policy "MyWord" 'camel-case)
                 "myWord"))
  (should (equal (upascal--apply-identifier-policy "X" 'camel-case) "x"))
  (should (equal (upascal--apply-identifier-policy "I1" 'camel-case) "i1"))
  (should (equal (upascal--apply-identifier-policy "&X" 'camel-case) "&x"))
  (should (equal (upascal--apply-identifier-policy "myWord" 'pascal-case)
                 "MyWord"))
  (should (equal (upascal--apply-identifier-policy "MYWORDS" 'camel-case)
                 "mywords"))
  (should (equal (upascal--apply-identifier-policy "MAX_COUNT" 'camel-case)
                 "max_count"))
  (should (equal (upascal--apply-identifier-policy "URL" 'camel-case)
                 "url"))
  (let ((upascal-format-identifier-policies
         '((enum-value . pascal-case))))
    (should (eq (upascal--identifier-policy-for 'enum-value) 'pascal-case))
    (should (upascal--identifier-policies-active-p)))
  (should (equal (upascal--apply-identifier-policy "MYWORDS" 'pascal-case)
                 "MYWORDS")))

(ert-deftest upascal-mode-syntax-properties ()
  (skip-unless (treesit-language-available-p 'pascal))
  (with-temp-buffer
    (insert "a := 1; // line\n")
    (insert "b := 2; (* block *)\n")
    (insert "c := 3; { brace }\n")
    (insert "s := 'it''s'; // tail\n")
    (insert "u := '(* not comment *)';\n")
    (let ((indent-tabs-mode nil))
      (upascal-mode)
      (syntax-propertize (point-max))
      (goto-char (point-min))
      (search-forward "line")
      (should (nth 4 (syntax-ppss))) ; inside // comment
      (goto-char (point-min))
      (search-forward "block")
      (should (nth 4 (syntax-ppss))) ; inside (* *) comment
      (goto-char (point-min))
      (search-forward "brace")
      (should (nth 4 (syntax-ppss))) ; inside { } comment
      (goto-char (point-min))
      (search-forward "it''s")
      (should (nth 3 (syntax-ppss))) ; inside string literal
      (goto-char (point-min))
      (search-forward "not comment")
      (should (nth 3 (syntax-ppss))) ; (* inside string is not a comment
      (should-not (nth 4 (syntax-ppss))))))

(ert-deftest upascal-mode-compile-command-and-parser ()
  (skip-unless (treesit-language-available-p 'pascal))
  (let ((mock (or (executable-find "echo") (executable-find "true"))))
    (skip-unless mock)
    (with-temp-buffer
      (insert "program p;\nbegin\nend.\n")
      (setq buffer-file-name (make-temp-file "upascal-test-" nil ".pas"))
      (unwind-protect
          (let ((indent-tabs-mode nil))
            (upascal-mode)
            (let ((upascal-fpc-program mock)
                  (upascal-build-directory nil))
              (let ((target (upascal--compile-target-for-buffer)))
                (should (eq (plist-get target :system) 'fpc))
                (let ((command (upascal--build-command target)))
                  (should (string-prefix-p
                           (concat (shell-quote-argument mock) " ") command))
                  (should (string-match-p (regexp-quote buffer-file-name)
                                          command)))))
            (let ((upascal-build-directory "build"))
              (let ((directory (file-name-directory
                                (upascal--executable-path-for-source
                                 buffer-file-name))))
                (should (equal (file-name-base (directory-file-name directory))
                               "build")))))
        (when (file-exists-p buffer-file-name)
          (delete-file buffer-file-name))
        (setq buffer-file-name nil)))))

(ert-deftest upascal-mode-error-parsing ()
  (let ((output "hello.pas(5,8) Error: Illegal expression\nhello.pas(6,3) Fatal: Syntax error\nFatal: Compilation aborted\n"))
    (let ((messages (upascal--parse-fpc-output output)))
      (should (= (length messages) 2))
      (should (equal (plist-get (nth 0 messages) :line) 5))
      (should (equal (plist-get (nth 0 messages) :col) 8))
      (should (equal (plist-get (nth 0 messages) :severity) "Error"))
      (should (equal (plist-get (nth 1 messages) :line) 6))
      (should (equal (plist-get (nth 1 messages) :severity) "Fatal")))))

(ert-deftest upascal-mode-flymake-diagnostics ()
  (skip-unless (treesit-language-available-p 'pascal))
  (with-temp-buffer
    (insert "program p;\nvar\n  x: Integer;\nbegin\n  x := ;\nend.\n")
    (let ((indent-tabs-mode nil))
      (upascal-mode)
      (let* ((source (make-temp-file "upascal-flymake-test-" nil ".pas"))
             (buffer-file-name source))
        (unwind-protect
            (let* ((output (format "%s(5,8) Error: Illegal expression\n"
                                   (file-name-nondirectory source)))
                   (diags (upascal--diagnostics-for-buffer
                           (current-buffer) source output)))
              (should (= (length diags) 1))
              (should (eq (flymake-diagnostic-type (car diags)) :error))
              (should (string-match-p "Illegal expression"
                                      (flymake-diagnostic-text (car diags)))))
          (when (file-exists-p source)
            (delete-file source))
          (setq buffer-file-name nil))))))

(ert-deftest upascal-mode-eglot-registration ()
  (require 'eglot)
  (let ((upascal-eglot-server-command '("pasls" "--stdio")))
    (upascal-eglot-install)
    (let ((lookup (eglot--lookup-mode 'upascal-mode)))
      (should (equal (cdar (car lookup)) "pascal"))
      (should (eq (cdr lookup) 'upascal-eglot-contact))
      (should (equal (upascal-eglot-contact nil nil)
                     '("pasls" "--stdio"))))))

(ert-deftest upascal-mode-debug-config ()
  (let ((mock (or (executable-find "echo") (executable-find "true"))))
    (skip-unless mock)
    (let ((upascal-lldb-dap-program mock)
          (upascal-debug-stop-on-entry t))
      (let ((config (upascal--dape-config 'lldb-dap
                                          "/tmp/prog" "/tmp" '("a" "b"))))
        (should (equal (plist-get config 'command) mock))
        (should (equal (plist-get config :type) "lldb-dap"))
        (should (equal (plist-get config :program) "/tmp/prog"))
        (should (equal (plist-get config :cwd) "/tmp"))
        (should (equal (plist-get config :args) ["a" "b"]))
        (should (eq (plist-get config :stopOnEntry) t))))
    (let ((upascal-gdb-program mock))
      (let ((config (upascal--dape-config 'gdb "/tmp/prog" "/tmp" nil)))
        (should (equal (plist-get config :type) "gdb"))
        (should (equal (plist-get config 'command-args)
                       '("--interpreter=dap")))))))

(ert-deftest upascal-mode-compile-if-fpc-available ()
  (skip-unless (treesit-language-available-p 'pascal))
  (let ((fpc (upascal--fpc-program-name upascal-fpc-program)))
    (skip-unless (and (stringp fpc) (file-executable-p fpc)))
    (let ((dir (make-temp-file "upascal-compile-test-" t)))
      (unwind-protect
          (let ((file (expand-file-name "hello.pas" dir)))
            (with-temp-file file
              (insert "program hello;\nbegin\n  WriteLn('ok');\nend.\n"))
            (let ((result (upascal--compile-file-sync file)))
              (should (eq (car result) 0))
              (should (file-executable-p
                       (upascal--executable-path-for-source file)))))
        (delete-directory dir t)))))

(ert-deftest upascal-mode-standalone-program-build ()
  (let ((fpc (upascal--fpc-program-name upascal-fpc-program)))
    (skip-unless (and (stringp fpc) (file-executable-p fpc)))
    (let ((dir (make-temp-file "upascal-standalone-test-" t)))
      (unwind-protect
          (let ((file (expand-file-name "hello.pas" dir)))
            (with-temp-file file
              (insert "program hello;\nbegin\n  WriteLn('ok');\nend.\n"))
            (should (eq (upascal--build-system-for-file file) 'fpc))
            (with-temp-buffer
              (setq buffer-file-name file)
              (should (equal (upascal--main-source-file) file))
              (setq buffer-file-name nil))
            (let ((result (upascal--compile-source-sync file)))
              (should (eq (car result) 0))
              (let ((exe (upascal--executable-path-for-file file)))
                (should (equal exe (upascal--executable-path-for-source file)))
                (should (file-executable-p exe)))))
        (delete-directory dir t)))))

(ert-deftest upascal-mode-lazbuild-project-build ()
  (let ((lazbuild (upascal--lazbuild-program-name upascal-lazbuild-program)))
    (skip-unless (and (stringp lazbuild) (file-executable-p lazbuild)))
    (let ((dir (make-temp-file "upascal-lazbuild-test-" t)))
      (unwind-protect
          (progn
            (make-directory (expand-file-name "units" dir) t)
            (with-temp-file (expand-file-name "app.lpr" dir)
              (insert "program app;\nuses helper;\nbegin\n  WriteLn(HelperValue);\nend.\n"))
            (with-temp-file (expand-file-name "units/helper.pas" dir)
              (insert "unit helper;\ninterface\nconst HelperValue = 42;\nimplementation\nend.\n"))
            (with-temp-file (expand-file-name "app.lpi" dir)
              (insert "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
                      "<CONFIG>\n"
                      "  <ProjectOptions>\n"
                      "    <Version Value=\"12\"/>\n"
                      "    <General><Title Value=\"app\"/></General>\n"
                      "    <Units>\n"
                      "      <Unit><Filename Value=\"app.lpr\"/>"
                      "<IsPartOfProject Value=\"True\"/></Unit>\n"
                      "      <Unit><Filename Value=\"units/helper.pas\"/>"
                      "<IsPartOfProject Value=\"True\"/>"
                      "<UnitName Value=\"helper\"/></Unit>\n"
                      "    </Units>\n"
                      "  </ProjectOptions>\n"
                      "  <CompilerOptions>\n"
                      "    <Version Value=\"11\"/>\n"
                      "    <Target><Filename Value=\"app\"/></Target>\n"
                      "    <SearchPaths>\n"
                      "      <OtherUnitFiles Value=\"units\"/>\n"
                      "      <UnitOutputDirectory Value=\"lib\"/>\n"
                      "    </SearchPaths>\n"
                      "  </CompilerOptions>\n"
                      "</CONFIG>\n"))
            (let ((source (expand-file-name "app.lpr" dir)))
              (should (eq (upascal--build-system-for-file source) 'lazbuild))
              (let ((result (upascal--compile-source-sync source)))
                (should (eq (car result) 0))
                (let ((exe (upascal--executable-path-for-file source)))
                  (should (file-executable-p exe))))))
        (delete-directory dir t)))))

(ert-deftest upascal-mode-ptop-if-available ()
  (skip-unless (treesit-language-available-p 'pascal))
  (let ((ptop (upascal--ptop-program-name upascal-ptop-program)))
    (skip-unless (and (stringp ptop) (file-executable-p ptop)))
    (with-temp-buffer
      (insert-file-contents (upascal-test--fixture "program.pas"))
      (let ((indent-tabs-mode nil))
        (upascal-mode)
        (let ((upascal-format-backend 'ptop))
          (upascal-format-buffer))
        (should (> (buffer-size) 0))
        (should (string-match-p "program" (downcase (buffer-string))))))))

(provide 'upascal-mode-test)

;;; upascal-mode-test.el ends here
