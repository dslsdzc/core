// === coreX86Table.cr ===
// The x86-64 HIT table as typed Core data, generated from core-x86.toml by
// tools/gen_core_x86_table.py. The backend links this table directly; no TOML
// is parsed at runtime.

fn coreX86StepBase() -> X86Step:
    return <
        prefix: [],
        rex: <wide: false, registerExtension: false, indexExtension: false, baseExtension: false>,
        opcode: [],
        modrmRegRole: none,
        modrmRegDigit: none,
        modrmRmRole: none,
        rmMode: X86RmMode::Register,
        modrmBaseRole: none,
        sibScale: 0,
        sibIndexRole: none,
        sibBaseRole: none,
        dispSize: 0,
        dispSource: none,
        immSize: none,
        immRole: none,
        immLiteral: none,
        immKind: none,
        relRole: none,
        relKind: none,
        relSize: none,
        condRole: none,
        glue: none,
    >

fn coreX86StepSub0() -> X86Step:
    base := coreX86StepBase()
    return base... {
        rex: <wide: true, registerExtension: true, indexExtension: false, baseExtension: true>,
        opcode: [41],
        modrmRegRole: X86Operand::Role(<role: X86Role::Source2>),
        modrmRmRole: X86Operand::Role(<role: X86Role::Destination>),
    }

fn coreX86StepNand0() -> X86Step:
    base := coreX86StepBase()
    return base... {
        rex: <wide: true, registerExtension: true, indexExtension: false, baseExtension: true>,
        opcode: [33],
        modrmRegRole: X86Operand::Role(<role: X86Role::Source2>),
        modrmRmRole: X86Operand::Role(<role: X86Role::Destination>),
    }

fn coreX86StepLoad0() -> X86Step:
    base := coreX86StepBase()
    return base... {
        rex: <wide: true, registerExtension: true, indexExtension: false, baseExtension: false>,
        opcode: [139],
        modrmRegRole: X86Operand::Role(<role: X86Role::Destination>),
        modrmRmRole: X86Operand::Role(<role: X86Role::Address>),
        rmMode: X86RmMode::BaseDisplacement,
    }

fn coreX86StepStore0() -> X86Step:
    base := coreX86StepBase()
    return base... {
        rex: <wide: true, registerExtension: true, indexExtension: false, baseExtension: false>,
        opcode: [137],
        modrmRegRole: X86Operand::Role(<role: X86Role::Value>),
        modrmRmRole: X86Operand::Role(<role: X86Role::Address>),
        rmMode: X86RmMode::BaseDisplacement,
    }

fn coreX86StepJump0() -> X86Step:
    base := coreX86StepBase()
    return base... {
        opcode: [233],
        relRole: X86Operand::Role(<role: X86Role::Source1>),
        relKind: X86RelocationKind::Event,
        relSize: 32,
    }

fn coreX86StepBranch0() -> X86Step:
    base := coreX86StepBase()
    return base... {
        rex: <wide: true, registerExtension: false, indexExtension: false, baseExtension: true>,
        opcode: [129],
        modrmRmRole: X86Operand::Role(<role: X86Role::Destination>),
        immRole: X86Operand::Role(<role: X86Role::Source2>),
        condRole: X86Operand::Role(<role: X86Role::Source1>),
        modrmRegDigit: 7,
        immSize: 4,
    }

fn coreX86StepBranch1() -> X86Step:
    base := coreX86StepBase()
    return base... {
        opcode: [15, 133],
        relRole: X86Operand::Role(<role: X86Role::Source3>),
        relKind: X86RelocationKind::Event,
        relSize: 32,
    }

fn coreX86StepCall0() -> X86Step:
    base := coreX86StepBase()
    return base... {
        opcode: [232],
        relRole: X86Operand::Role(<role: X86Role::Source1>),
        relKind: X86RelocationKind::Function,
        relSize: 32,
        glue: X86Glue::Call,
    }

fn coreX86StepBranchEq0() -> X86Step:
    base := coreX86StepBase()
    return base... {
        rex: <wide: true, registerExtension: false, indexExtension: false, baseExtension: true>,
        opcode: [129],
        modrmRmRole: X86Operand::Role(<role: X86Role::Destination>),
        immRole: X86Operand::Role(<role: X86Role::Source2>),
        condRole: X86Operand::Role(<role: X86Role::Source1>),
        modrmRegDigit: 7,
        immSize: 4,
    }

fn coreX86StepBranchEq1() -> X86Step:
    base := coreX86StepBase()
    return base... {
        opcode: [15, 132],
        relRole: X86Operand::Role(<role: X86Role::Source3>),
        relKind: X86RelocationKind::Event,
        relSize: 32,
    }

fn coreX86StepBranchLt0() -> X86Step:
    base := coreX86StepBase()
    return base... {
        rex: <wide: true, registerExtension: false, indexExtension: false, baseExtension: true>,
        opcode: [129],
        modrmRmRole: X86Operand::Role(<role: X86Role::Destination>),
        immRole: X86Operand::Role(<role: X86Role::Source2>),
        condRole: X86Operand::Role(<role: X86Role::Source1>),
        modrmRegDigit: 7,
        immSize: 4,
    }

fn coreX86StepBranchLt1() -> X86Step:
    base := coreX86StepBase()
    return base... {
        opcode: [15, 140],
        relRole: X86Operand::Role(<role: X86Role::Source3>),
        relKind: X86RelocationKind::Event,
        relSize: 32,
    }

fn coreX86StepBranchLe0() -> X86Step:
    base := coreX86StepBase()
    return base... {
        rex: <wide: true, registerExtension: false, indexExtension: false, baseExtension: true>,
        opcode: [129],
        modrmRmRole: X86Operand::Role(<role: X86Role::Destination>),
        immRole: X86Operand::Role(<role: X86Role::Source2>),
        condRole: X86Operand::Role(<role: X86Role::Source1>),
        modrmRegDigit: 7,
        immSize: 4,
    }

fn coreX86StepBranchLe1() -> X86Step:
    base := coreX86StepBase()
    return base... {
        opcode: [15, 142],
        relRole: X86Operand::Role(<role: X86Role::Source3>),
        relKind: X86RelocationKind::Event,
        relSize: 32,
    }

fn coreX86StepBranchGt0() -> X86Step:
    base := coreX86StepBase()
    return base... {
        rex: <wide: true, registerExtension: false, indexExtension: false, baseExtension: true>,
        opcode: [129],
        modrmRmRole: X86Operand::Role(<role: X86Role::Destination>),
        immRole: X86Operand::Role(<role: X86Role::Source2>),
        condRole: X86Operand::Role(<role: X86Role::Source1>),
        modrmRegDigit: 7,
        immSize: 4,
    }

fn coreX86StepBranchGt1() -> X86Step:
    base := coreX86StepBase()
    return base... {
        opcode: [15, 143],
        relRole: X86Operand::Role(<role: X86Role::Source3>),
        relKind: X86RelocationKind::Event,
        relSize: 32,
    }

fn coreX86StepBranchGe0() -> X86Step:
    base := coreX86StepBase()
    return base... {
        rex: <wide: true, registerExtension: false, indexExtension: false, baseExtension: true>,
        opcode: [129],
        modrmRmRole: X86Operand::Role(<role: X86Role::Destination>),
        immRole: X86Operand::Role(<role: X86Role::Source2>),
        condRole: X86Operand::Role(<role: X86Role::Source1>),
        modrmRegDigit: 7,
        immSize: 4,
    }

fn coreX86StepBranchGe1() -> X86Step:
    base := coreX86StepBase()
    return base... {
        opcode: [15, 141],
        relRole: X86Operand::Role(<role: X86Role::Source3>),
        relKind: X86RelocationKind::Event,
        relSize: 32,
    }

fn coreX86StepCstStr0() -> X86Step:
    base := coreX86StepBase()
    return base... {
        opcode: [144],
        glue: X86Glue::StringConst,
    }

fn coreX86StepRef0() -> X86Step:
    base := coreX86StepBase()
    return base... {
        rex: <wide: true, registerExtension: true, indexExtension: false, baseExtension: false>,
        opcode: [141],
        modrmRegRole: X86Operand::Role(<role: X86Role::Destination>),
        modrmRmRole: X86Operand::Role(<role: X86Role::Address>),
        rmMode: X86RmMode::BaseDisplacement,
        dispSize: 4,
        glue: X86Glue::Ref,
    }

fn coreX86StepAlloc0() -> X86Step:
    base := coreX86StepBase()
    return base... {
        opcode: [144],
        glue: X86Glue::Alloc,
    }

fn coreX86StepTrap0() -> X86Step:
    base := coreX86StepBase()
    return base... {
        opcode: [144],
        glue: X86Glue::Trap,
    }

fn coreX86StepRet0() -> X86Step:
    base := coreX86StepBase()
    return base... {
        opcode: [195],
        glue: X86Glue::Return,
    }

fn coreX86StepExtern0() -> X86Step:
    base := coreX86StepBase()
    return base... {
        opcode: [232],
        relRole: X86Operand::Role(<role: X86Role::Source1>),
        relKind: X86RelocationKind::External,
        relSize: 32,
        glue: X86Glue::Extern,
    }

fn coreX86StepFnaddr0() -> X86Step:
    base := coreX86StepBase()
    return base

fn coreX86StepCallind0() -> X86Step:
    base := coreX86StepBase()
    return base

fn coreX86StepI2f0() -> X86Step:
    base := coreX86StepBase()
    return base

fn coreX86StepF2i0() -> X86Step:
    base := coreX86StepBase()
    return base

fn coreX86StepDadd0() -> X86Step:
    base := coreX86StepBase()
    return base

fn coreX86StepDsub0() -> X86Step:
    base := coreX86StepBase()
    return base

fn coreX86StepDmul0() -> X86Step:
    base := coreX86StepBase()
    return base

fn coreX86StepDdiv0() -> X86Step:
    base := coreX86StepBase()
    return base

fn coreX86StepDcmp0() -> X86Step:
    base := coreX86StepBase()
    return base

fn coreX86StepLoadIndirect0() -> X86Step:
    base := coreX86StepBase()
    return base... {
        rex: <wide: true, registerExtension: true, indexExtension: false, baseExtension: false>,
        opcode: [139],
        modrmRegRole: X86Operand::Role(<role: X86Role::Destination>),
        modrmRmRole: X86Operand::Role(<role: X86Role::Address>),
        rmMode: X86RmMode::BaseDisplacement,
    }

fn coreX86StepStoreIndirect0() -> X86Step:
    base := coreX86StepBase()
    return base... {
        rex: <wide: true, registerExtension: true, indexExtension: false, baseExtension: false>,
        opcode: [137],
        modrmRegRole: X86Operand::Role(<role: X86Role::Value>),
        modrmRmRole: X86Operand::Role(<role: X86Role::Address>),
        rmMode: X86RmMode::BaseDisplacement,
    }

fn coreX86EventSub() -> X86Event:
    return <
        id: 1,
        name: "sub",
        inputs: 2,
        outputs: 1,
        sideEffect: "pure",
        steps: [coreX86StepSub0()],
    >

fn coreX86EventNand() -> X86Event:
    return <
        id: 2,
        name: "nand",
        inputs: 2,
        outputs: 1,
        sideEffect: "pure",
        steps: [coreX86StepNand0()],
    >

fn coreX86EventLoad() -> X86Event:
    return <
        id: 3,
        name: "load",
        inputs: 1,
        outputs: 1,
        sideEffect: "effect",
        steps: [coreX86StepLoad0()],
    >

fn coreX86EventStore() -> X86Event:
    return <
        id: 4,
        name: "store",
        inputs: 2,
        outputs: 0,
        sideEffect: "effect",
        steps: [coreX86StepStore0()],
    >

fn coreX86EventJump() -> X86Event:
    return <
        id: 5,
        name: "jump",
        inputs: 1,
        outputs: 0,
        sideEffect: "pure",
        steps: [coreX86StepJump0()],
    >

fn coreX86EventBranch() -> X86Event:
    return <
        id: 6,
        name: "branch",
        inputs: 3,
        outputs: 0,
        sideEffect: "pure",
        steps: [coreX86StepBranch0(), coreX86StepBranch1()],
    >

fn coreX86EventCall() -> X86Event:
    return <
        id: 7,
        name: "call",
        inputs: 3,
        outputs: 1,
        sideEffect: "effect",
        steps: [coreX86StepCall0()],
    >

fn coreX86EventBranchEq() -> X86Event:
    return <
        id: 12,
        name: "branchEq",
        inputs: 3,
        outputs: 0,
        sideEffect: "pure",
        steps: [coreX86StepBranchEq0(), coreX86StepBranchEq1()],
    >

fn coreX86EventBranchLt() -> X86Event:
    return <
        id: 13,
        name: "branchLt",
        inputs: 3,
        outputs: 0,
        sideEffect: "pure",
        steps: [coreX86StepBranchLt0(), coreX86StepBranchLt1()],
    >

fn coreX86EventBranchLe() -> X86Event:
    return <
        id: 14,
        name: "branchLe",
        inputs: 3,
        outputs: 0,
        sideEffect: "pure",
        steps: [coreX86StepBranchLe0(), coreX86StepBranchLe1()],
    >

fn coreX86EventBranchGt() -> X86Event:
    return <
        id: 15,
        name: "branchGt",
        inputs: 3,
        outputs: 0,
        sideEffect: "pure",
        steps: [coreX86StepBranchGt0(), coreX86StepBranchGt1()],
    >

fn coreX86EventBranchGe() -> X86Event:
    return <
        id: 16,
        name: "branchGe",
        inputs: 3,
        outputs: 0,
        sideEffect: "pure",
        steps: [coreX86StepBranchGe0(), coreX86StepBranchGe1()],
    >

fn coreX86EventCstStr() -> X86Event:
    return <
        id: 17,
        name: "cstStr",
        inputs: 1,
        outputs: 1,
        sideEffect: "pure",
        steps: [coreX86StepCstStr0()],
    >

fn coreX86EventRef() -> X86Event:
    return <
        id: 18,
        name: "ref",
        inputs: 1,
        outputs: 1,
        sideEffect: "pure",
        steps: [coreX86StepRef0()],
    >

fn coreX86EventAlloc() -> X86Event:
    return <
        id: 19,
        name: "alloc",
        inputs: 1,
        outputs: 1,
        sideEffect: "effect",
        steps: [coreX86StepAlloc0()],
    >

fn coreX86EventTrap() -> X86Event:
    return <
        id: 29,
        name: "trap",
        inputs: 0,
        outputs: 0,
        sideEffect: "effect",
        steps: [coreX86StepTrap0()],
    >

fn coreX86EventRet() -> X86Event:
    return <
        id: 8,
        name: "ret",
        inputs: 0,
        outputs: 0,
        sideEffect: "pure",
        steps: [coreX86StepRet0()],
    >

fn coreX86EventExtern() -> X86Event:
    return <
        id: 9,
        name: "extern",
        inputs: 1,
        outputs: 0,
        sideEffect: "effect",
        steps: [coreX86StepExtern0()],
    >

fn coreX86EventFnaddr() -> X86Event:
    return <
        id: 32,
        name: "fnaddr",
        inputs: 1,
        outputs: 1,
        sideEffect: "pure",
        steps: [coreX86StepFnaddr0()],
    >

fn coreX86EventCallind() -> X86Event:
    return <
        id: 20,
        name: "callind",
        inputs: 3,
        outputs: 1,
        sideEffect: "effect",
        steps: [coreX86StepCallind0()],
    >

fn coreX86EventI2f() -> X86Event:
    return <
        id: 21,
        name: "i2f",
        inputs: 1,
        outputs: 1,
        sideEffect: "pure",
        steps: [coreX86StepI2f0()],
    >

fn coreX86EventF2i() -> X86Event:
    return <
        id: 22,
        name: "f2i",
        inputs: 1,
        outputs: 1,
        sideEffect: "pure",
        steps: [coreX86StepF2i0()],
    >

fn coreX86EventDadd() -> X86Event:
    return <
        id: 23,
        name: "dadd",
        inputs: 2,
        outputs: 1,
        sideEffect: "pure",
        steps: [coreX86StepDadd0()],
    >

fn coreX86EventDsub() -> X86Event:
    return <
        id: 24,
        name: "dsub",
        inputs: 2,
        outputs: 1,
        sideEffect: "pure",
        steps: [coreX86StepDsub0()],
    >

fn coreX86EventDmul() -> X86Event:
    return <
        id: 25,
        name: "dmul",
        inputs: 2,
        outputs: 1,
        sideEffect: "pure",
        steps: [coreX86StepDmul0()],
    >

fn coreX86EventDdiv() -> X86Event:
    return <
        id: 26,
        name: "ddiv",
        inputs: 2,
        outputs: 1,
        sideEffect: "pure",
        steps: [coreX86StepDdiv0()],
    >

fn coreX86EventDcmp() -> X86Event:
    return <
        id: 27,
        name: "dcmp",
        inputs: 2,
        outputs: 1,
        sideEffect: "pure",
        steps: [coreX86StepDcmp0()],
    >

fn coreX86EventLoadIndirect() -> X86Event:
    return <
        id: 30,
        name: "loadIndirect",
        inputs: 1,
        outputs: 1,
        sideEffect: "effect",
        steps: [coreX86StepLoadIndirect0()],
    >

fn coreX86EventStoreIndirect() -> X86Event:
    return <
        id: 31,
        name: "storeIndirect",
        inputs: 2,
        outputs: 0,
        sideEffect: "effect",
        steps: [coreX86StepStoreIndirect0()],
    >

fn coreX86Runtime() -> X86Runtime:
    return <
        callMechanism: X86CallMechanism::Stack,
        returnAddressPlacement: X86ReturnAddressPlacement::Pushed,
        stackGrowth: X86StackGrowth::Down,
        parameterMode: X86ParameterMode::Registers,
        parameterRegisters: [7, 6, 2, 1, 8, 9],
        saveRegisters: [3, 12, 13, 14, 15],
        externEntry: X86ExternEntry::CallRelative32,
        externResolution: X86ExternResolution::ExternalRelocation,
    >

fn coreX86Table() -> X86Table:
    return <
        name: "core-x86-min",
        events: [
            coreX86EventSub(),
            coreX86EventNand(),
            coreX86EventLoad(),
            coreX86EventStore(),
            coreX86EventJump(),
            coreX86EventBranch(),
            coreX86EventCall(),
            coreX86EventBranchEq(),
            coreX86EventBranchLt(),
            coreX86EventBranchLe(),
            coreX86EventBranchGt(),
            coreX86EventBranchGe(),
            coreX86EventCstStr(),
            coreX86EventRef(),
            coreX86EventAlloc(),
            coreX86EventTrap(),
            coreX86EventRet(),
            coreX86EventExtern(),
            coreX86EventFnaddr(),
            coreX86EventCallind(),
            coreX86EventI2f(),
            coreX86EventF2i(),
            coreX86EventDadd(),
            coreX86EventDsub(),
            coreX86EventDmul(),
            coreX86EventDdiv(),
            coreX86EventDcmp(),
            coreX86EventLoadIndirect(),
            coreX86EventStoreIndirect(),
        ],
        runtime: coreX86Runtime(),
    >
