;;; upascal-keywords.el --- Tree-sitter node names for Pascal  -*- lexical-binding: t; -*-

;;; Commentary:

;; Keyword, operator and constant node types of tree-sitter-pascal.

;;; Code:

(defconst upascal--keyword-nodes
  '(kAbsolute kAbstract kAlias kAnd kArray kAs kAsm kAssembler kBegin kCase
    kCdecl kClass kConst kConstref kConstructor kCppdecl kCvar kDefault
    kDelayed kDeprecated kDestructor kDispId kDispInterface kDiv kDo kDownto
    kDynamic kElse kEnd kExcept kExperimental kExport kExports kExternal kFar
    kFile kFinalization kFinally kFor kForward kFunction kGeneric kGoto
    kHardfloat kHelper kIf kImplementation kImplements kIn kIndex kInherited
    kInitialization kInline kInterface kInterrupt kIocheck kIs kLabel kLibrary
    kLocal kMessage kMod kMs_abi_cdecl kMs_abi_default kMwpascal kName kNear
    kNodefault kNoreturn kNostackframe kNot kObjccategory kObjcclass
    kObjcprotocol kObject kOf kOn kOperator kOptional kOr kOut
    kOverload kOverride kPacked kPascal kPlatform kPrivate kProcedure kProgram
    kProperty kProtected kPublic kPublished kRaise kRead kRecord kReference
    kRegister kReintroduce kRepeat kRequired kResourcestring kSafecall
    kSaveregisters kSealed kSet kShl kShr kSoftfloat kSpecialize kStatic
    kStdcall kStored kStrict kString kSysv_abi_cdecl kSysv_abi_default kThen
    kThreadvar kTo kTry kType kUnimplemented kUnit kUntil kUses kVar kVarargs
    kVectorcall kVirtual kWhile kWinapi kWith kWrite kXor)
  "Tree-sitter node types for Pascal keywords.")

(defconst upascal--operator-nodes
  '(kAdd kAssign kAssignAdd kAssignDiv kAssignMul kAssignSub kAt kDot kEq
    kFdiv kGt kGte kHat kLt kLte kMul kNeq kSub)
  "Tree-sitter node types for Pascal operators.")

(defconst upascal--constant-nodes
  '(kFalse kNil kTrue)
  "Tree-sitter node types for Pascal constant literals.")

(defconst upascal--delimiter-nodes
  '(kEndDot)
  "Tree-sitter node types for Pascal statement delimiters.")

(defconst upascal--visibility-nodes
  '(kPrivate kProtected kPublic kPublished kStrict kRequired kOptional)
  "Tree-sitter node types for visibility specifiers.")

(defconst upascal--closing-keyword-nodes
  '(kEnd kEndDot kUntil kElse kExcept kFinally kOtherwise)
  "Tree-sitter node types aligned with their opening construct.")

(provide 'upascal-keywords)

;;; upascal-keywords.el ends here
