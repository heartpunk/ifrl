import Support

def main : IO UInt32 := pure (if nativeAnswer 41 == 42 then 0 else 1)
