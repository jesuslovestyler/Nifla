// Nifla — Stone 72 proof harness fragment: the finders oracle.
//
// This is NOT a standalone program. findAssembler
// (src/Compiler.swift) is internal and any oracle main
// could call it, but findLLVMTool (src/BareCompilerARM.swift)
// is private — scoped to its own file. So run-finders.sh
// builds its oracle by copying src/BareCompilerARM.swift
// into a scratch folder, appending THIS fragment to the
// copy, and checking the copy's first bytes against the
// original byte for byte before compiling. The src/
// originals are never touched, and the logic under test
// is the toolchain's own, character for character.
//
//     finders-oracle assembler     prints findAssembler()'s
//                                  answer, or "not found"
//     finders-oracle llvm <name>   prints findLLVMTool(name)'s
//                                  answer, or "not found"
//
// Either way it leaves 0: found and not-found are both
// answers, and the gate compares the spoken answer and
// the parting number together.
//
// Part of Nifla, a public-domain programming language by
// Tyler Kovalevich. See the Unlicense in the LICENSE file
// at the root of this repository.

@main
struct FindersOracle {
    static func main() {
        let args = CommandLine.arguments
        if args.count == 2 && args[1] == "assembler" {
            print(findAssembler() ?? "not found")
        } else if args.count == 3 && args[1] == "llvm" {
            print(findLLVMTool(args[2]) ?? "not found")
        } else {
            FileHandle.standardError.write(Data("usage: finders-oracle assembler|llvm <name>\n".utf8))
            exit(2)
        }
    }
}
