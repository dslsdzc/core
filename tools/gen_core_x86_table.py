#!/usr/bin/env python3
"""Generate src/arch/x86_64/coreX86Table.cr from core-x86.toml.

The generated file is typed Core data (X86Table records), not an escaped TOML
string: the backend links the table directly instead of parsing TOML at runtime.
"""
import sys
import tomllib

ROLE = {
    "dst": "Destination",
    "src1": "Source1",
    "src2": "Source2",
    "src3": "Source3",
    "addr": "Address",
    "val": "Value",
    "cond": "Condition",
    "lit": "Literal",
    "base": "Base",
    "index": "Index",
}
RM_MODE = {0: "Register", 1: "BaseDisplacement", 2: "Sib"}
REL_KIND = {"event": "Event", "func": "Function", "extern": "External"}
GLUE = {
    "call": "Call",
    "extern": "Extern",
    "return": "Return",
    "stringConst": "StringConst",
    "ref": "Ref",
    "alloc": "Alloc",
    "trap": "Trap",
}


def camel(name: str) -> str:
    return name[:1].upper() + name[1:]


def operand(role: str) -> str:
    return f"X86Operand::Role(<role: X86Role::{ROLE[role]}>)" if role in ROLE else None


def step_fields(step: dict) -> list[str]:
    fields = []
    if "prefix" in step:
        fields.append("prefix: [" + ", ".join(str(v) for v in step["prefix"]) + "],")
    rex_bits = [step.get("rex_w", 0), step.get("rex_r", 0), step.get("rex_x", 0), step.get("rex_b", 0)]
    if any(rex_bits):
        fields.append(
            "rex: <wide: "
            + ("true" if rex_bits[0] else "false")
            + ", registerExtension: "
            + ("true" if rex_bits[1] else "false")
            + ", indexExtension: "
            + ("true" if rex_bits[2] else "false")
            + ", baseExtension: "
            + ("true" if rex_bits[3] else "false")
            + ">,"
        )
    if "opcode" in step:
        fields.append("opcode: [" + ", ".join(str(v) for v in step["opcode"]) + "],")
    for key, field in (
        ("modrm_reg_role", "modrmRegRole"),
        ("modrm_rm_role", "modrmRmRole"),
        ("modrm_base_role", "modrmBaseRole"),
        ("sib_index_role", "sibIndexRole"),
        ("sib_base_role", "sibBaseRole"),
        ("disp_source", "dispSource"),
        ("imm_role", "immRole"),
        ("rel_role", "relRole"),
        ("cond_role", "condRole"),
    ):
        if key in step:
            fields.append(f"{field}: {operand(step[key])},")
    if "modrm_reg_digit" in step:
        fields.append(f"modrmRegDigit: {step['modrm_reg_digit']},")
    if "rm_mode" in step and step["rm_mode"] != 0:
        fields.append(f"rmMode: X86RmMode::{RM_MODE[step['rm_mode']]},")
    for key, field in (("sib_scale", "sibScale"), ("disp_size", "dispSize")):
        if step.get(key):
            fields.append(f"{field}: {step[key]},")
    if "imm_size" in step:
        fields.append(f"immSize: {step['imm_size']},")
    if "imm_lit" in step:
        fields.append(f"immLiteral: {step['imm_lit']},")
    if "imm_kind" in step:
        fields.append("immKind: X86ImmediateKind::FunctionAddress,")
    if "rel_kind" in step:
        fields.append(f"relKind: X86RelocationKind::{REL_KIND[step['rel_kind']]},")
    if "rel_size" in step:
        fields.append(f"relSize: {step['rel_size']},")
    if "glue" in step:
        fields.append(f"glue: X86Glue::{GLUE[step['glue']]},")
    return fields


def main() -> int:
    data = tomllib.load(open("src/arch/x86_64/core-x86.toml", "rb"))
    events = data["event"]
    lines = [
        "// === coreX86Table.cr ===",
        "// The x86-64 HIT table as typed Core data, generated from core-x86.toml by",
        "// tools/gen_core_x86_table.py. The backend links this table directly; no TOML",
        "// is parsed at runtime.",
        "",
        "fn coreX86StepBase() -> X86Step:",
        "    return <",
        "        prefix: [],",
        "        rex: <wide: false, registerExtension: false, indexExtension: false, baseExtension: false>,",
        "        opcode: [],",
        "        modrmRegRole: none,",
        "        modrmRegDigit: none,",
        "        modrmRmRole: none,",
        "        rmMode: X86RmMode::Register,",
        "        modrmBaseRole: none,",
        "        sibScale: 0,",
        "        sibIndexRole: none,",
        "        sibBaseRole: none,",
        "        dispSize: 0,",
        "        dispSource: none,",
        "        immSize: none,",
        "        immRole: none,",
        "        immLiteral: none,",
        "        immKind: none,",
        "        relRole: none,",
        "        relKind: none,",
        "        relSize: none,",
        "        condRole: none,",
        "        glue: none,",
        "    >",
        "",
    ]
    step_map = {}
    for event in events:
        names = []
        for index, step in enumerate(event["proj"][0]["step"]):
            name = f"coreX86Step{camel(event['name'])}{index}"
            names.append(name)
            fields = step_fields(step)
            lines.append(f"fn {name}() -> X86Step:")
            lines.append("    base := coreX86StepBase()")
            if fields:
                lines.append("    return base... {")
                for field in fields:
                    lines.append(f"        {field}")
                lines.append("    }")
            else:
                lines.append("    return base")
            lines.append("")
        step_map[event["name"]] = names
    for event in events:
        steps = ", ".join(f"{name}()" for name in step_map[event["name"]])
        lines.append(f"fn coreX86Event{camel(event['name'])}() -> X86Event:")
        lines.append("    return <")
        lines.append(f"        id: {event['id']},")
        lines.append(f"        name: \"{event['name']}\",")
        lines.append(f"        inputs: {event['inputs']},")
        lines.append(f"        outputs: {event['outputs']},")
        lines.append(f"        sideEffect: \"{event['side_effect']}\",")
        lines.append(f"        steps: [{steps}],")
        lines.append("    >")
        lines.append("")
    lines.append("fn coreX86Runtime() -> X86Runtime:")
    lines.append("    return <")
    lines.append("        callMechanism: X86CallMechanism::Stack,")
    lines.append("        returnAddressPlacement: X86ReturnAddressPlacement::Pushed,")
    lines.append("        stackGrowth: X86StackGrowth::Down,")
    lines.append("        parameterMode: X86ParameterMode::Registers,")
    lines.append("        parameterRegisters: [7, 6, 2, 1, 8, 9],")
    lines.append("        saveRegisters: [3, 12, 13, 14, 15],")
    lines.append("        externEntry: X86ExternEntry::CallRelative32,")
    lines.append("        externResolution: X86ExternResolution::ExternalRelocation,")
    lines.append("    >")
    lines.append("")
    lines.append("fn coreX86Table() -> X86Table:")
    lines.append("    return <")
    lines.append("        name: \"core-x86-min\",")
    lines.append("        events: [")
    for event in events:
        lines.append(f"            coreX86Event{camel(event['name'])}(),")
    lines.append("        ],")
    lines.append("        runtime: coreX86Runtime(),")
    lines.append("    >")
    lines.append("")
    text = "\n".join(lines)
    target = "src/arch/x86_64/coreX86Table.cr"
    if "--check" in sys.argv[1:]:
        try:
            current = open(target, encoding="utf-8").read()
        except FileNotFoundError:
            current = None
        if current != text:
            print("error: coreX86Table.cr is stale; run tools/gen_core_x86_table.py")
            return 1
        print("coreX86Table.cr matches core-x86.toml")
        return 0
    open(target, "w", encoding="utf-8").write(text)
    print("wrote " + target)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
