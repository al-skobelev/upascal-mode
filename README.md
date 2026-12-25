# upascal-mode

An Emacs major mode for Free Pascal (including Unleashed Free Pascal) and
Delphi.

Features:

- tree-sitter based font locking, Imenu, defun navigation and outline mode;
- configurable indentation and formatting, including identifier
  capitalization, operator and call spacing policies, and the external
  `ptop` formatter;
- building with FPC, `lazbuild` or `dcc32`, with compiler error navigation
  in a Compilation buffer;
- running the compiled program in a `comint` buffer;
- debugging through Dape (`lldb-dap` or `gdb`), GDB MI and `realgud-lldb`;
- syntax checking with Flymake, an optional Flycheck checker and the
  `upascal-check-syntax` command;
- Eglot integration with the `pasls` language server;
- a `Pascal` menu bar menu with build, run, check, debug, format and Eglot commands;
- a transient command menu on `C-c .` (`upascal-transient`).

Requirements: Emacs 29.1 or newer with tree-sitter support. Building
requires Free Pascal (`fpc` or an `fpc.sh` wrapper) and optionally
Lazarus (`lazbuild`). Optional tools: `ptop`, Dape (`lldb-dap` or GDB
14+), `gdb`, `realgud-lldb`, `pasls`.

## Installation

The project is a regular Emacs package: `upascal-mode.el` carries the
package headers, `upascal-mode-pkg.el` describes the package, and
`upascal-mode-autoloads.el` contains the generated autoloads.

With `use-package` and a package archive:

```elisp
(use-package upascal-mode
  :ensure t
  :mode "\\.\\(?:pas\\|pp\\|p\\|inc\\|dpr\\|lpr\\|dpk\\)\\'"
  :custom
  (upascal-indent-offset 2)
  (upascal-enable-flymake t))
```

With a local checkout, let `use-package` add the directory to the load
path:

```elisp
(use-package upascal-mode
  :load-path "~/path/to/upascal-mode"
  :mode "\\.\\(?:pas\\|pp\\|p\\|inc\\|dpr\\|lpr\\|dpk\\)\\'"
  :custom
  (upascal-indent-offset 2))
```

The same declarations work with `straight.el` or `package-vc-install`;
no machine-specific load path is baked into the package.

Without `use-package`:

```elisp
(add-to-list 'load-path "~/path/to/upascal-mode")
(require 'upascal-mode)
```

The mode is enabled for `.pas`, `.pp`, `.p`, `.inc`, `.dpr`, `.lpr` and
`.dpk` files.

Tree-sitter highlighting and indentation need the `pascal` grammar. The
mode uses the original `Isopod/tree-sitter-pascal` project (version 0.10.3
or newer). The `bolsen/tree-sitter-pascal` fork was last updated in August
2025 and lags behind the original: it lacks the fixes for `sealed` and
`safecall`, a bare `raise;`, property re-publication without a type, and
`$` in identifier continuations. Its only unique addition is support for
the `otherwise` keyword, which the original grammar does not provide.

```elisp
;; If the grammar is not installed yet:
M-x upascal-install-grammar
```

Loading the mode adds this entry to `treesit-language-source-alist`:

```elisp
(pascal "https://github.com/Isopod/tree-sitter-pascal" "master")
```

The grammar can also be installed manually:

```elisp
(add-to-list 'treesit-language-source-alist
             '(pascal "https://github.com/Isopod/tree-sitter-pascal" "master"))
(treesit-install-language-grammar 'pascal)
```

After editing or updating the package files in place, unload the currently
loaded modules so the next `require` reads the new files:

```elisp
M-x upascal-unload
;; or reload immediately:
M-x upascal-reload
```

`upascal-unload` removes all `upascal-*` features; the next
`M-x upascal-mode` or `(require 'upascal-mode)` loads the updated files.
`upascal-reload` unloads and requires the package in one step.

## Commands and key bindings

| Keys | Command | Purpose |
| --- | --- | --- |
| `C-c C-c` | `upascal-compile` | Build the current file or a Lazarus project (`C-u` edits the command) |
| `C-c C-r` | `upascal-run` | Build and run the program (`C-u` prompts for arguments) |
| `C-c C-v` | `upascal-check-syntax` | Check syntax and show FPC messages |
| `C-c C-d` | `upascal-debug` | Build with debug information and start a debugger |
| `C-c C-f` | `upascal-format-buffer` | Format the buffer |
| `C-c C-e` | `upascal-eglot-ensure` | Start Eglot |
| `C-c .` | `upascal-transient` | Open the transient command menu |

Also available: `upascal-compile-file`, `upascal-compile-project`,
`upascal-indent-line`, `upascal-indent-region`, `upascal-indent-buffer`,
`upascal-format-region`, `upascal-format-identifiers-buffer`,
`upascal-format-identifiers-region`, `upascal-format-spacing-buffer`,
`upascal-format-spacing-region`, `upascal-ptop-format-buffer`,
`upascal-ptop-format-region` and `upascal-clean-check-cache`.

## Tool paths

Tool lookup is intentionally generic. Each tool is resolved in this order:

1. its customization variable (`upascal-fpc-program`,
   `upascal-lazbuild-program`, `upascal-ptop-program`,
   `upascal-lldb-dap-program`, `upascal-gdb-program`, or
   `upascal-eglot-server-command`);
2. its environment variable (`FPC`, `LAZBUILD`, `PTOP`, `PASLS`,
   `LLDB_DAP`, `GDB`);
3. tools shipped next to the detected FPC binary and the usual Lazarus
   layout around it;
4. `exec-path`.

For FPC, a sibling `fpc.sh` wrapper is preferred when it exists next to
`fpc`, because fpcup-style installations use that wrapper to load the
matching `fpc.cfg`. Paths can be set explicitly if the defaults do not fit:

```elisp
(setq upascal-fpc-program "/path/to/fpc") ; or "/path/to/fpc.sh"
(setq upascal-lazbuild-program "/path/to/lazbuild")
(setq upascal-ptop-program "/path/to/ptop")
```

## Building and running

```elisp
(setq upascal-build-system 'auto)       ; auto, fpc, lazbuild or delphi
(setq upascal-fpc-options '("-Mobjfpc" "-Sh"))
(setq upascal-compile-options nil)
(setq upascal-build-directory nil)      ; nil means next to the source file
(setq upascal-lazbuild-options nil)
(setq upascal-delphi-program "dcc32")
(setq upascal-run-args nil)
(setq upascal-run-compiles t)
```

In `auto` mode, `lazbuild` is used when a `.lpi` or `.lpk` file is found
in the current directory or above it. For `.dpr` files, Delphi is selected
when `dcc32` is available; otherwise FPC is used with `-Mdelphi`. In all
other cases the current file is built with FPC.  `upascal-run` and
`upascal-debug` use the same build system as `upascal-compile`: for
Lazarus projects they invoke `lazbuild` and take the executable name from
the project's `<Target><Filename>` setting.

FPC, Lazarus and Delphi compiler messages are parsed in Compilation mode.
The supported format is `file(line,column) Error: message`.

For running, a source file with `program` is looked up among the current
file, the main file declared in `.lpi`, and `.lpr`/`.dpr` files in the
project. The program and its output open in a `comint` buffer, so input can
be typed interactively.

## Syntax checking

Flymake is enabled automatically in mode buffers unless `flycheck-mode` or
`global-flycheck-mode` is active. Checking runs FPC with `-s` (stop before
assembling and linking):

```elisp
(setq upascal-check-options '("-s" "-vwn"))
(setq upascal-check-directory nil) ; intermediate files in the temp directory
(setq upascal-enable-flymake t)
```

When Flycheck is loaded, it registers the `upascal-fpc` checker. It can be
chained with `eglot-check`, for example:

```elisp
(with-eval-after-load 'flycheck
  (flycheck-add-next-checker 'eglot-check 'upascal-fpc))
```

FPC messages without a column number or a file name
(`Fatal: Compilation aborted`) are not turned into Flymake diagnostics, but
they are visible in the `M-x upascal-check-syntax` buffer.

## Formatting and indentation

```elisp
(setq upascal-indent-offset 2)
(setq upascal-indent-continuation-offset 2)
(setq upascal-indent-align-args t)
(setq upascal-indent-asm t)
```

Indentation is derived from the syntax tree. It supports `begin`/`end`,
`if`/`then`/`else`, `for`, `while`, `repeat`/`until`, `case`,
`try`/`except`/`finally`, `on ... do` handlers, `with`, classes,
interfaces, records, variant records, `private`/`public` sections,
`var`/`const`/`type`/`uses`, nested routines, multi-line argument lists and
expression continuations.

Built-in formatting:

```elisp
(setq upascal-format-backend 'builtin) ; or 'ptop
(setq upascal-format-keyword-case nil) ; nil, lower, upper or capitalize
(setq upascal-format-trim-trailing-whitespace t)
(setq upascal-format-align-comments nil)  ; t, a number or nil
```

`capitalize` uppercases the first letter of a keyword: `begin` → `Begin`,
`procedure` → `Procedure`. Strings and comments are left unchanged.
`upascal-format-align-comments` aligns trailing `//` comments; a number
sets the minimum column.

### Identifier capitalization

`upascal-format-identifier-policies` maps identifier categories to case
policies. The built-in formatter classifies identifiers by their
declarations, type references, call sites and surrounding syntax:

```elisp
(setq upascal-format-identifier-policies
      '((unit . pascal-case)        ; unit, program and library names
        (type . pascal-case)        ; types and type references
        (constant . upper)          ; constants
        (enum-value . camel-case)  ; enumeration values
        (variable . camel-case)     ; variables and fields
        (parameter . camel-case)    ; routine and property parameters
        (property . camel-case)     ; property names
        (routine . camel-case)      ; procedures, functions and methods
        (other . nil)))           ; unclassified identifiers
```

Available policies:

- `nil` — keep the identifier as written;
- `lower` — lowercase the whole word;
- `upper` — uppercase the whole word;
- `capitalize` — uppercase the first letter and lowercase the rest;
- `camel-case` — lowercase the first letter of a mixed-case word
  (`DoWork` → `doWork`); all-uppercase words are lowercased completely
  (`MYWORDS` → `mywords`, `X` → `x`);
- `pascal-case` — uppercase the first letter while keeping the rest
  (`myType` → `MyType`).

By default all policies are `nil` (leave unchanged) except `enum-value`,
which defaults to `camel-case`. The identifier pass runs as part of
`upascal-format-buffer` and `upascal-format-region` when the backend is
`builtin`. It can also be applied alone with
`upascal-format-identifiers-buffer` or `upascal-format-identifiers-region`
(also available from the `Pascal` menu as **Format Identifiers**).

### Spacing

Two options control whitespace normalization in the built-in formatter:

```elisp
(setq upascal-format-space-around-operators 'keep)
(setq upascal-format-space-before-routine-args 'keep)
```

`keep` enforces spaces, `remove` removes them, and `nil` leaves the
spacing unchanged.

- `upascal-format-space-around-operators` applies to binary operators
  `:=`, `+=`, `-=`, `*=`, `/=`, `=`, `<>`, `<`, `<=`, `>`, `>=`, `+`,
  `-`, `*`, `/`, `and`, `or`, `xor`, `div`, `mod`, `shl`, `shr`, `in`,
  `is`, `as`.  `keep` puts one space on each side; `remove` removes
  spaces around symbolic operators on the same line.  Word operators
  always keep one separating space.  Unary `-X`, pointers and
  dereferences (`@X`, `P^`), member access `.` and generic brackets
  `<...>` are left unchanged; the unary `not` keyword gets a space after
  it.
- `upascal-format-space-before-routine-args` applies after routine names
  in declarations and calls: `keep` puts one space before a non-empty
  argument list (`Foo (A, B)`, `procedure Bar (X: Integer)`); `remove`
  removes whitespace before the opening parenthesis (`Foo(A, B)`).
  Empty lists are normalized to `Foo()` when either policy is active.

The spacing pass runs as part of `upascal-format-buffer` and
`upascal-format-region` when the backend is `builtin`.  It can also be
applied separately with `upascal-format-spacing-buffer` or
`upascal-format-spacing-region` (menu item **Format Spacing**).

External formatting with Free Pascal `ptop`:

```elisp
(setq upascal-format-backend 'ptop)
(setq upascal-ptop-options nil)
(setq upascal-ptop-config-file "~/.ptop.cfg")
```

A `ptop` options file can be generated with:

```sh
ptop -g ~/.ptop.cfg
```

Without `upascal-ptop-config-file`, `ptop` receives `-i` with
`upascal-indent-offset`. `ptop` processes the buffer or region through a
temporary file and replaces the text with its output.

## Debugging

```elisp
(setq upascal-debugger-backend 'auto) ; auto, dape, gdb, gud or realgud-lldb
(setq upascal-debug-adapter 'auto)    ; auto, lldb-dap or gdb
(setq upascal-lldb-dap-program nil)   ; LLDB_DAP, PATH and macOS toolchain
(setq upascal-gdb-program nil)        ; GDB environment variable and PATH
(setq upascal-debug-compile-options '("-g" "-gl" "-O-"))
(setq upascal-debug-args nil)
(setq upascal-debug-stop-on-entry nil)
```

To debug a program:

1. Open its main source file (a `.pas` file with `program`, or the
   `.lpr`/`.dpr` file of a project).  If a unit is open, `upascal-debug`
   prompts for the main source file.
2. Optionally set breakpoints with `C-x C-a b`
   (`dape-breakpoint-toggle`) or `M-x dape-breakpoint-toggle`.  This can
   be done before starting the debugger.
3. Run `C-c C-d` (`upascal-debug`) or `M-x upascal-debug`.  With a prefix
   argument (`C-u C-c C-d`), it prompts for program arguments.
4. `upascal-debug` saves the current buffer, compiles the main source file
   and starts the debugger.  For Lazarus projects it builds through
   `lazbuild`; for plain programs it runs FPC with
   `upascal-compile-options` and `upascal-debug-compile-options`.
5. Dape then opens its REPL and info windows.  The default Dape commands
   use the `C-x C-a` prefix: `c` continue, `n` next, `s` step in, `o` step
   out, `b` toggle breakpoint, `i` show info windows, `x` evaluate,
   `w` watch, `r` restart, `K` kill, `q` quit.

The debugger backend is chosen as follows:

- Dape with an `lldb-dap` or `gdb` configuration when Dape and an adapter
  (`lldb-dap` or GDB 14+ with DAP support) are available;
- otherwise GDB MI through `gdb` or `gud-gdb`;
- otherwise `realgud-lldb`.

Check the selected backend with
`M-: (upascal--debug-backend)`.  For Lazarus projects,
`upascal-debug-compile-options` is not passed to `lazbuild`: make sure the
project's build mode includes debug information, or set
`(setq upascal-lazbuild-options '("--bm=Debug"))`.

## Eglot and the language server

The mode registers itself in `eglot-server-programs` with the `"pascal"`
language identifier:

```elisp
(defun upascal-eglot-contact (_interactive _project) ...)
;; entry: ((upascal-mode :language-id "pascal") . upascal-eglot-contact)
```

By default `pasls` is resolved from the `PASLS` environment variable and
`exec-path`. Configuration:

```elisp
(setq upascal-eglot-server-command '("pasls" "--stdio"))
(setq upascal-eglot-auto-start nil)
```

`M-x upascal-eglot-ensure` or `C-c C-e` starts Eglot for the current
buffer. If the server is missing, a message suggests setting
`upascal-eglot-server-command`. Server diagnostics are shown through
Flymake; the built-in FPC check is disabled while Eglot manages the buffer
(controlled by `upascal-flymake-when-eglot`).

## Tests

```sh
emacs --batch -L . -l test/upascal-mode-test.el \
      -f ert-run-tests-batch-and-exit
```

The tests cover parsing and font locking, indentation on the sample files
in `test/fixtures`, formatting, syntax properties for comments and strings,
FPC message parsing, Flymake, Eglot registration, Dape configuration,
building with FPC (when available) and formatting with `ptop` (when
available).

## Grammar version

The mode targets `Isopod/tree-sitter-pascal` version 0.10.3 or newer
(commit `576a5c2` from 14 December 2026). That version parses `sealed`,
`safecall`, a bare `raise;`, property re-publication without a type, and
`$` in identifiers; all 26 mode tests pass against it.

If Emacs reports a mismatch between the grammar and the highlighting
rules, update the grammar with `M-x upascal-install-grammar`, or remove the
installed `libtree-sitter-pascal.*` file and install it again. If
`treesit-language-source-alist` contains an entry for
`bolsen/tree-sitter-pascal`, replace it with
`https://github.com/Isopod/tree-sitter-pascal`.

The original grammar does not parse `otherwise` in `case` (a Free Pascal
extension). Such a line produces an error node in the syntax tree; the word
is still highlighted by a fallback rule, but full support for this
extension requires a grammar that parses it (for example, the
`bolsen/tree-sitter-pascal` fork, if its other gaps are acceptable).
