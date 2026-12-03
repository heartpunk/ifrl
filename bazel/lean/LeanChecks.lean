import Lake.CLI.BuiltinLint
import Lake.CLI.Shake

open Lean

def main (args : List String) : IO UInt32 := do
  initSearchPath (← findSysroot)
  let sources ← getSrcSearchPath
  match args with
  | "shake" :: modules =>
    let mods := modules.toArray.map String.toName
    for mod in mods do
      let source ← sources.findWithExt "lean" mod
      let some source := source
        | throw <| IO.userError s!"missing Shake source for {mod}"
      let _ ← IO.FS.readFile source
    Lake.Shake.run { mods, keepPublic := true, githubStyle := true } sources
  | "lint" :: first :: rest =>
    Lake.BuiltinLint.run { mods := (first :: rest).toArray.map String.toName, srcSearchPath := sources }
  | _ => throw <| IO.userError "expected shake or lint with module roots"
