import Lake.Check.Axioms

-- Same parser and dependency walk as Lean 4.36 Lake.Check.checkUsedAxioms.
def main (args : List String) : IO Unit := do
  let [path] := args | throw <| IO.userError "expected one export"
  let env ← LeanExport.parseStream <| .ofHandle (← IO.FS.Handle.mk path .read)
  if env.constOrder.isEmpty then throw <| IO.userError "empty export"
  let allowed := #[``propext, ``Classical.choice, ``Quot.sound]
  let used := Lake.Check.usedAxioms env
  for (ax, ref) in used do
    unless allowed.contains ax do
      throw <| IO.userError s!"Axiom '{ax}' is not permitted; it is used by '{ref}'"
  IO.println ("axioms=" ++ String.intercalate "," (used.toList.map fun item => item.1.toString))
