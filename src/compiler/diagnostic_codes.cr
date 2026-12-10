// === diagnostic_codes.cr ===
// The single diagnostic code registry: ErrorCode itself.
//
// Code identity is the ErrorCode enum. This file only assigns the stable
// display form (category letter + five digits) and the severity word; it
// does not keep a second list of codes.

fn errorCodeCategory(code: ErrorCode) -> string:
    return match code:
        | ErrorCode::PExpected => "Syntax"
        | ErrorCode::PToplevel => "Syntax"
        | ErrorCode::PExpr => "Syntax"
        | ErrorCode::PArrSize => "Syntax"
        | ErrorCode::PPattern => "Syntax"
        | ErrorCode::PBracket => "Syntax"
        | ErrorCode::PSemi => "Syntax"
        | ErrorCode::PStructEmpty => "Syntax"
        | ErrorCode::PEnumEmpty => "Syntax"
        | ErrorCode::PFnEmpty => "Syntax"
        | ErrorCode::PParamType => "Syntax"
        | ErrorCode::PGenericList => "Syntax"
        | ErrorCode::PFieldSyntax => "Syntax"
        | ErrorCode::PMatchEmpty => "Syntax"
        | ErrorCode::PPatBind => "Syntax"
        | ErrorCode::PImportPath => "Syntax"
        | ErrorCode::PFileid => "Syntax"
        | ErrorCode::PVarDecl => "Syntax"
        | ErrorCode::PLitOverflow => "Syntax"
        | ErrorCode::PTooManyParams => "Syntax"
        | ErrorCode::PNestedFn => "Syntax"
        | ErrorCode::PEnumLimit => "Syntax"
        | ErrorCode::PStructLimit => "Syntax"
        | ErrorCode::PExternOptional => "Syntax"
        | ErrorCode::PToplevelToken => "Syntax"
        | ErrorCode::PApxTag => "Syntax"
        | ErrorCode::PInterpUnclosed => "Syntax"
        | ErrorCode::PInterpType => "Syntax"
        | ErrorCode::PInterpHoleLeak => "Syntax"
        | ErrorCode::PStructLitSep => "Syntax"
        | ErrorCode::NUndefined => "Name"
        | ErrorCode::NStruct => "Name"
        | ErrorCode::NField => "Name"
        | ErrorCode::NEnumCon => "Name"
        | ErrorCode::NEnumVar => "Name"
        | ErrorCode::NFunc => "Name"
        | ErrorCode::NType => "Name"
        | ErrorCode::NMethod => "Name"
        | ErrorCode::NGenericType => "Name"
        | ErrorCode::NGenericParam => "Name"
        | ErrorCode::NDuplicate => "Name"
        | ErrorCode::NDupField => "Name"
        | ErrorCode::NDupVariant => "Name"
        | ErrorCode::NDupFunc => "Name"
        | ErrorCode::NFileidConflict => "Name"
        | ErrorCode::NModule => "Name"
        | ErrorCode::NProject => "Name"
        | ErrorCode::NCycle => "Name"
        | ErrorCode::NImportFile => "Name"
        | ErrorCode::NImportRead => "Name"
        | ErrorCode::NReexport => "Name"
        | ErrorCode::IInfer => "Type"
        | ErrorCode::IInferGlobal => "Type"
        | ErrorCode::IInferRet => "Type"
        | ErrorCode::IInferGeneric => "Type"
        | ErrorCode::IAmbiguous => "Type"
        | ErrorCode::IInfinite => "Type"
        | ErrorCode::TaAssign => "Type"
        | ErrorCode::TaDecl => "Type"
        | ErrorCode::TaBatch => "Type"
        | ErrorCode::TaImmutable => "Type"
        | ErrorCode::TaNotMut => "Type"
        | ErrorCode::TaGlobalMut => "Type"
        | ErrorCode::TaTupleArity => "Type"
        | ErrorCode::TaUnknownTag => "Type"
        | ErrorCode::TaCast => "Type"
        | ErrorCode::TfReturn => "Type"
        | ErrorCode::TfMissingRet => "Type"
        | ErrorCode::TfExtraRet => "Type"
        | ErrorCode::TfBranchRet => "Type"
        | ErrorCode::TfArgCount => "Type"
        | ErrorCode::TfArgTooMany => "Type"
        | ErrorCode::TfArgType => "Type"
        | ErrorCode::TfMethodNotFound => "Type"
        | ErrorCode::TfMethodArgCnt => "Type"
        | ErrorCode::TfMethodArgTyp => "Type"
        | ErrorCode::TfNonStruct => "Type"
        | ErrorCode::TfNoMain => "Type"
        | ErrorCode::TfMainSig => "Type"
        | ErrorCode::TfSelfParam => "Type"
        | ErrorCode::TfSelfRequired => "Type"
        | ErrorCode::TfCallNotFound => "Type"
        | ErrorCode::TfAmbiguous => "Type"
        | ErrorCode::TbAdd => "Type"
        | ErrorCode::TbSub => "Type"
        | ErrorCode::TbMul => "Type"
        | ErrorCode::TbDiv => "Type"
        | ErrorCode::TbMod => "Type"
        | ErrorCode::TbCmp => "Type"
        | ErrorCode::TbOrder => "Type"
        | ErrorCode::TbAndOr => "Type"
        | ErrorCode::TbStrConcat => "Type"
        | ErrorCode::TuNeg => "Type"
        | ErrorCode::TuNot => "Type"
        | ErrorCode::TuDeref => "Type"
        | ErrorCode::TcIfCond => "ControlFlow"
        | ErrorCode::TcIfBranch => "ControlFlow"
        | ErrorCode::TcIfNoElse => "ControlFlow"
        | ErrorCode::TcWhileCond => "ControlFlow"
        | ErrorCode::TcBreakVal => "ControlFlow"
        | ErrorCode::TcBreakOut => "ControlFlow"
        | ErrorCode::TcContOut => "ControlFlow"
        | ErrorCode::TmEnum => "Type"
        | ErrorCode::TmArmType => "Type"
        | ErrorCode::TmExhaust => "Type"
        | ErrorCode::TmRedundant => "Type"
        | ErrorCode::TmWildcardOrder => "Type"
        | ErrorCode::TmArgCnt => "Type"
        | ErrorCode::TmArgType => "Type"
        | ErrorCode::TmBindDup => "Type"
        | ErrorCode::TmNested => "Type"
        | ErrorCode::TkIndex => "Type"
        | ErrorCode::TkElemType => "Type"
        | ErrorCode::TkSizeType => "Type"
        | ErrorCode::TkSizeNeg => "Type"
        | ErrorCode::TkSliceBounds => "Type"
        | ErrorCode::TkSliceLen => "Type"
        | ErrorCode::TkForIter => "Type"
        | ErrorCode::TkForType => "Type"
        | ErrorCode::TsMissingField => "Type"
        | ErrorCode::TsUnknownField => "Type"
        | ErrorCode::TsFieldType => "Type"
        | ErrorCode::TsFieldDup => "Type"
        | ErrorCode::TgArgCount => "Generic"
        | ErrorCode::TgBound => "Generic"
        | ErrorCode::TgAmbig => "Generic"
        | ErrorCode::TgNonterm => "Generic"
        | ErrorCode::BBorrowMut => "Borrow"
        | ErrorCode::BBorrowImmut => "Borrow"
        | ErrorCode::BBorrowMut2 => "Borrow"
        | ErrorCode::BUseWhileBorrowed => "Borrow"
        | ErrorCode::BEscape => "Borrow"
        | ErrorCode::BLifetime => "Borrow"
        | ErrorCode::BPermission => "Borrow"
        | ErrorCode::RDivZero => "Runtime"
        | ErrorCode::ROob => "Runtime"
        | ErrorCode::ROverflow => "Runtime"
        | ErrorCode::RLossyConvert => "Runtime"
        | ErrorCode::EReadFile => "Io"
        | ErrorCode::EWriteFile => "Io"
        | ErrorCode::ECcrCorrupt => "Io"
        | ErrorCode::ECcrOpen => "Io"
        | ErrorCode::IceUnexpected => "Internal"
        | ErrorCode::IceOverflow => "Internal"
        | ErrorCode::IceUnsupported => "Internal"
        | ErrorCode::IceTyIndet => "Internal"
        | ErrorCode::VCheckFalse => "Type"
        | ErrorCode::VBadTag => "Type"
        | ErrorCode::VAnnSyntax => "Type"
        | ErrorCode::VResultShadow => "Type"
        | ErrorCode::VNotBool => "Type"
        | ErrorCode::VCallBanned => "Type"
        | ErrorCode::VVariantInt => "Type"
        | ErrorCode::VOldContext => "Type"
        | ErrorCode::VResultCtx => "Type"
        | ErrorCode::VSpecCall => "Type"
        | ErrorCode::VTacticCtx => "Type"
        | ErrorCode::VTacticUnsup => "Type"
        | ErrorCode::CtNotEvaluable => "Type"
        | ErrorCode::CtBudget => "Type"
        | ErrorCode::CtForbidden => "Type"
        | ErrorCode::CtReflect => "Type"
        | ErrorCode::CtGenerated => "Type"
        | ErrorCode::SxRule => "Internal"
        | ErrorCode::SxConflict => "Internal"
        | ErrorCode::SxBudget => "Internal"
        | ErrorCode::SxExpansion => "Internal"
        | ErrorCode::EdUnknown => "Io"
        | ErrorCode::EdConflict => "Io"
        | ErrorCode::EdUnsatisfiable => "Io"
        | ErrorCode::EdUnknownAlias => "Io"
        | ErrorCode::EdConfig => "Io"
        | ErrorCode::EdBackend => "Io"
        | ErrorCode::LLexical => "Lexical"
        | ErrorCode::LLayout => "Lexical"

fn errorCodeNumber(code: ErrorCode) -> int:
    return match code:
        | ErrorCode::PExpected => 1
        | ErrorCode::PToplevel => 2
        | ErrorCode::PExpr => 3
        | ErrorCode::PArrSize => 4
        | ErrorCode::PPattern => 5
        | ErrorCode::PBracket => 6
        | ErrorCode::PSemi => 7
        | ErrorCode::PStructEmpty => 8
        | ErrorCode::PEnumEmpty => 9
        | ErrorCode::PFnEmpty => 10
        | ErrorCode::PParamType => 11
        | ErrorCode::PGenericList => 12
        | ErrorCode::PFieldSyntax => 13
        | ErrorCode::PMatchEmpty => 14
        | ErrorCode::PPatBind => 15
        | ErrorCode::PImportPath => 16
        | ErrorCode::PFileid => 17
        | ErrorCode::PVarDecl => 18
        | ErrorCode::PLitOverflow => 19
        | ErrorCode::PTooManyParams => 20
        | ErrorCode::PNestedFn => 21
        | ErrorCode::PEnumLimit => 22
        | ErrorCode::PStructLimit => 23
        | ErrorCode::PExternOptional => 24
        | ErrorCode::PToplevelToken => 25
        | ErrorCode::PApxTag => 26
        | ErrorCode::PInterpUnclosed => 27
        | ErrorCode::PInterpType => 28
        | ErrorCode::PInterpHoleLeak => 29
        | ErrorCode::PStructLitSep => 30
        | ErrorCode::NUndefined => 1
        | ErrorCode::NStruct => 2
        | ErrorCode::NField => 3
        | ErrorCode::NEnumCon => 4
        | ErrorCode::NEnumVar => 5
        | ErrorCode::NFunc => 6
        | ErrorCode::NType => 7
        | ErrorCode::NMethod => 8
        | ErrorCode::NGenericType => 9
        | ErrorCode::NGenericParam => 10
        | ErrorCode::NDuplicate => 11
        | ErrorCode::NDupField => 12
        | ErrorCode::NDupVariant => 13
        | ErrorCode::NDupFunc => 14
        | ErrorCode::NFileidConflict => 15
        | ErrorCode::NModule => 16
        | ErrorCode::NProject => 17
        | ErrorCode::NCycle => 18
        | ErrorCode::NImportFile => 19
        | ErrorCode::NImportRead => 20
        | ErrorCode::NReexport => 21
        | ErrorCode::IInfer => 1
        | ErrorCode::IInferGlobal => 2
        | ErrorCode::IInferRet => 3
        | ErrorCode::IInferGeneric => 4
        | ErrorCode::IAmbiguous => 5
        | ErrorCode::IInfinite => 6
        | ErrorCode::TaAssign => 7
        | ErrorCode::TaDecl => 8
        | ErrorCode::TaBatch => 9
        | ErrorCode::TaImmutable => 10
        | ErrorCode::TaNotMut => 11
        | ErrorCode::TaGlobalMut => 12
        | ErrorCode::TaTupleArity => 13
        | ErrorCode::TaUnknownTag => 14
        | ErrorCode::TaCast => 15
        | ErrorCode::TfReturn => 16
        | ErrorCode::TfMissingRet => 17
        | ErrorCode::TfExtraRet => 18
        | ErrorCode::TfBranchRet => 19
        | ErrorCode::TfArgCount => 20
        | ErrorCode::TfArgTooMany => 21
        | ErrorCode::TfArgType => 22
        | ErrorCode::TfMethodNotFound => 23
        | ErrorCode::TfMethodArgCnt => 24
        | ErrorCode::TfMethodArgTyp => 25
        | ErrorCode::TfNonStruct => 26
        | ErrorCode::TfNoMain => 27
        | ErrorCode::TfMainSig => 28
        | ErrorCode::TfSelfParam => 29
        | ErrorCode::TfSelfRequired => 30
        | ErrorCode::TfCallNotFound => 31
        | ErrorCode::TfAmbiguous => 32
        | ErrorCode::TbAdd => 33
        | ErrorCode::TbSub => 34
        | ErrorCode::TbMul => 35
        | ErrorCode::TbDiv => 36
        | ErrorCode::TbMod => 37
        | ErrorCode::TbCmp => 38
        | ErrorCode::TbOrder => 39
        | ErrorCode::TbAndOr => 40
        | ErrorCode::TbStrConcat => 41
        | ErrorCode::TuNeg => 42
        | ErrorCode::TuNot => 43
        | ErrorCode::TuDeref => 44
        | ErrorCode::TcIfCond => 1
        | ErrorCode::TcIfBranch => 2
        | ErrorCode::TcIfNoElse => 3
        | ErrorCode::TcWhileCond => 4
        | ErrorCode::TcBreakVal => 5
        | ErrorCode::TcBreakOut => 6
        | ErrorCode::TcContOut => 7
        | ErrorCode::TmEnum => 45
        | ErrorCode::TmArmType => 46
        | ErrorCode::TmExhaust => 47
        | ErrorCode::TmRedundant => 48
        | ErrorCode::TmWildcardOrder => 49
        | ErrorCode::TmArgCnt => 50
        | ErrorCode::TmArgType => 51
        | ErrorCode::TmBindDup => 52
        | ErrorCode::TmNested => 53
        | ErrorCode::TkIndex => 54
        | ErrorCode::TkElemType => 55
        | ErrorCode::TkSizeType => 56
        | ErrorCode::TkSizeNeg => 57
        | ErrorCode::TkSliceBounds => 58
        | ErrorCode::TkSliceLen => 59
        | ErrorCode::TkForIter => 60
        | ErrorCode::TkForType => 61
        | ErrorCode::TsMissingField => 62
        | ErrorCode::TsUnknownField => 63
        | ErrorCode::TsFieldType => 64
        | ErrorCode::TsFieldDup => 65
        | ErrorCode::TgArgCount => 1
        | ErrorCode::TgBound => 2
        | ErrorCode::TgAmbig => 3
        | ErrorCode::TgNonterm => 4
        | ErrorCode::BBorrowMut => 1
        | ErrorCode::BBorrowImmut => 2
        | ErrorCode::BBorrowMut2 => 3
        | ErrorCode::BUseWhileBorrowed => 4
        | ErrorCode::BEscape => 5
        | ErrorCode::BLifetime => 6
        | ErrorCode::BPermission => 7
        | ErrorCode::RDivZero => 1
        | ErrorCode::ROob => 2
        | ErrorCode::ROverflow => 3
        | ErrorCode::RLossyConvert => 4
        | ErrorCode::EReadFile => 1
        | ErrorCode::EWriteFile => 2
        | ErrorCode::ECcrCorrupt => 3
        | ErrorCode::ECcrOpen => 4
        | ErrorCode::IceUnexpected => 1
        | ErrorCode::IceOverflow => 2
        | ErrorCode::IceUnsupported => 3
        | ErrorCode::IceTyIndet => 4
        | ErrorCode::VCheckFalse => 66
        | ErrorCode::VBadTag => 67
        | ErrorCode::VAnnSyntax => 68
        | ErrorCode::VResultShadow => 69
        | ErrorCode::VNotBool => 70
        | ErrorCode::VCallBanned => 71
        | ErrorCode::VVariantInt => 72
        | ErrorCode::VOldContext => 73
        | ErrorCode::VResultCtx => 74
        | ErrorCode::VSpecCall => 75
        | ErrorCode::VTacticCtx => 76
        | ErrorCode::VTacticUnsup => 77
        | ErrorCode::CtNotEvaluable => 78
        | ErrorCode::CtBudget => 79
        | ErrorCode::CtForbidden => 80
        | ErrorCode::CtReflect => 81
        | ErrorCode::CtGenerated => 82
        | ErrorCode::SxRule => 5
        | ErrorCode::SxConflict => 6
        | ErrorCode::SxBudget => 7
        | ErrorCode::SxExpansion => 8
        | ErrorCode::EdUnknown => 5
        | ErrorCode::EdConflict => 6
        | ErrorCode::EdUnsatisfiable => 7
        | ErrorCode::EdUnknownAlias => 8
        | ErrorCode::EdConfig => 9
        | ErrorCode::EdBackend => 10
        | ErrorCode::LLexical => 1
        | ErrorCode::LLayout => 2

fn errorCodeCategoryLetter(category: string) -> string:
    return match category:
        | "Lexical" => "L"
        | "Syntax" => "S"
        | "Name" => "U"
        | "Type" => "T"
        | "Generic" => "G"
        | "Borrow" => "B"
        | "ControlFlow" => "F"
        | "Runtime" => "R"
        | "Io" => "O"
        | "Internal" => "I"
        | _ => "I"

fn errorCodeText(code: ErrorCode) -> string:
    value := intStr(errorCodeNumber(code))
    while strlen(value) < 5:
        value = "0" + value
    return errorCodeCategoryLetter(errorCodeCategory(code)) + value

fn diagnosticSeverityWord(severity: DiagnosticSeverity) -> string:
    return match severity:
        | DiagnosticSeverity::Error => "error"
        | DiagnosticSeverity::Warning => "warning"
        | DiagnosticSeverity::Note => "note"

fn allErrorCodes() -> [ErrorCode]:
    return [
        ErrorCode::PExpected,
        ErrorCode::PToplevel,
        ErrorCode::PExpr,
        ErrorCode::PArrSize,
        ErrorCode::PPattern,
        ErrorCode::PBracket,
        ErrorCode::PSemi,
        ErrorCode::PStructEmpty,
        ErrorCode::PEnumEmpty,
        ErrorCode::PFnEmpty,
        ErrorCode::PParamType,
        ErrorCode::PGenericList,
        ErrorCode::PFieldSyntax,
        ErrorCode::PMatchEmpty,
        ErrorCode::PPatBind,
        ErrorCode::PImportPath,
        ErrorCode::PFileid,
        ErrorCode::PVarDecl,
        ErrorCode::PLitOverflow,
        ErrorCode::PTooManyParams,
        ErrorCode::PNestedFn,
        ErrorCode::PEnumLimit,
        ErrorCode::PStructLimit,
        ErrorCode::PExternOptional,
        ErrorCode::PToplevelToken,
        ErrorCode::PApxTag,
        ErrorCode::PInterpUnclosed,
        ErrorCode::PInterpType,
        ErrorCode::PInterpHoleLeak,
        ErrorCode::PStructLitSep,
        ErrorCode::NUndefined,
        ErrorCode::NStruct,
        ErrorCode::NField,
        ErrorCode::NEnumCon,
        ErrorCode::NEnumVar,
        ErrorCode::NFunc,
        ErrorCode::NType,
        ErrorCode::NMethod,
        ErrorCode::NGenericType,
        ErrorCode::NGenericParam,
        ErrorCode::NDuplicate,
        ErrorCode::NDupField,
        ErrorCode::NDupVariant,
        ErrorCode::NDupFunc,
        ErrorCode::NFileidConflict,
        ErrorCode::NModule,
        ErrorCode::NProject,
        ErrorCode::NCycle,
        ErrorCode::NImportFile,
        ErrorCode::NImportRead,
        ErrorCode::NReexport,
        ErrorCode::IInfer,
        ErrorCode::IInferGlobal,
        ErrorCode::IInferRet,
        ErrorCode::IInferGeneric,
        ErrorCode::IAmbiguous,
        ErrorCode::IInfinite,
        ErrorCode::TaAssign,
        ErrorCode::TaDecl,
        ErrorCode::TaBatch,
        ErrorCode::TaImmutable,
        ErrorCode::TaNotMut,
        ErrorCode::TaGlobalMut,
        ErrorCode::TaTupleArity,
        ErrorCode::TaUnknownTag,
        ErrorCode::TaCast,
        ErrorCode::TfReturn,
        ErrorCode::TfMissingRet,
        ErrorCode::TfExtraRet,
        ErrorCode::TfBranchRet,
        ErrorCode::TfArgCount,
        ErrorCode::TfArgTooMany,
        ErrorCode::TfArgType,
        ErrorCode::TfMethodNotFound,
        ErrorCode::TfMethodArgCnt,
        ErrorCode::TfMethodArgTyp,
        ErrorCode::TfNonStruct,
        ErrorCode::TfNoMain,
        ErrorCode::TfMainSig,
        ErrorCode::TfSelfParam,
        ErrorCode::TfSelfRequired,
        ErrorCode::TfCallNotFound,
        ErrorCode::TfAmbiguous,
        ErrorCode::TbAdd,
        ErrorCode::TbSub,
        ErrorCode::TbMul,
        ErrorCode::TbDiv,
        ErrorCode::TbMod,
        ErrorCode::TbCmp,
        ErrorCode::TbOrder,
        ErrorCode::TbAndOr,
        ErrorCode::TbStrConcat,
        ErrorCode::TuNeg,
        ErrorCode::TuNot,
        ErrorCode::TuDeref,
        ErrorCode::TcIfCond,
        ErrorCode::TcIfBranch,
        ErrorCode::TcIfNoElse,
        ErrorCode::TcWhileCond,
        ErrorCode::TcBreakVal,
        ErrorCode::TcBreakOut,
        ErrorCode::TcContOut,
        ErrorCode::TmEnum,
        ErrorCode::TmArmType,
        ErrorCode::TmExhaust,
        ErrorCode::TmRedundant,
        ErrorCode::TmWildcardOrder,
        ErrorCode::TmArgCnt,
        ErrorCode::TmArgType,
        ErrorCode::TmBindDup,
        ErrorCode::TmNested,
        ErrorCode::TkIndex,
        ErrorCode::TkElemType,
        ErrorCode::TkSizeType,
        ErrorCode::TkSizeNeg,
        ErrorCode::TkSliceBounds,
        ErrorCode::TkSliceLen,
        ErrorCode::TkForIter,
        ErrorCode::TkForType,
        ErrorCode::TsMissingField,
        ErrorCode::TsUnknownField,
        ErrorCode::TsFieldType,
        ErrorCode::TsFieldDup,
        ErrorCode::TgArgCount,
        ErrorCode::TgBound,
        ErrorCode::TgAmbig,
        ErrorCode::TgNonterm,
        ErrorCode::BBorrowMut,
        ErrorCode::BBorrowImmut,
        ErrorCode::BBorrowMut2,
        ErrorCode::BUseWhileBorrowed,
        ErrorCode::BEscape,
        ErrorCode::BLifetime,
        ErrorCode::BPermission,
        ErrorCode::RDivZero,
        ErrorCode::ROob,
        ErrorCode::ROverflow,
        ErrorCode::RLossyConvert,
        ErrorCode::EReadFile,
        ErrorCode::EWriteFile,
        ErrorCode::ECcrCorrupt,
        ErrorCode::ECcrOpen,
        ErrorCode::IceUnexpected,
        ErrorCode::IceOverflow,
        ErrorCode::IceUnsupported,
        ErrorCode::IceTyIndet,
        ErrorCode::VCheckFalse,
        ErrorCode::VBadTag,
        ErrorCode::VAnnSyntax,
        ErrorCode::VResultShadow,
        ErrorCode::VNotBool,
        ErrorCode::VCallBanned,
        ErrorCode::VVariantInt,
        ErrorCode::VOldContext,
        ErrorCode::VResultCtx,
        ErrorCode::VSpecCall,
        ErrorCode::VTacticCtx,
        ErrorCode::VTacticUnsup,
        ErrorCode::CtNotEvaluable,
        ErrorCode::CtBudget,
        ErrorCode::CtForbidden,
        ErrorCode::CtReflect,
        ErrorCode::CtGenerated,
        ErrorCode::SxRule,
        ErrorCode::SxConflict,
        ErrorCode::SxBudget,
        ErrorCode::SxExpansion,
        ErrorCode::EdUnknown,
        ErrorCode::EdConflict,
        ErrorCode::EdUnsatisfiable,
        ErrorCode::EdUnknownAlias,
        ErrorCode::EdConfig,
        ErrorCode::EdBackend,
        ErrorCode::LLexical,
        ErrorCode::LLayout,
    ]

fn validateDiagnosticCodes() -> [string]:
    problems: [string], mut = []
    codes := allErrorCodes()
    outer: int, mut = 0
    while outer < sequenceCount(codes):
        inner: int, mut = outer + 1
        while inner < sequenceCount(codes):
            if errorCodeText(codes[outer]) == errorCodeText(codes[inner]):
                problems = [...problems, "duplicate diagnostic code " + errorCodeText(codes[outer])]
            inner += 1
        if errorCodeNumber(codes[outer]) < 1:
            problems = [...problems, "non-positive diagnostic number for " + errorCodeText(codes[outer])]
        outer += 1
    return problems

