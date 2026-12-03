"""Compile one Lake-resolved module against the declared artifact inputs."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


def parse(arguments):
    lean, source, module, setup, output, roots, *arguments = arguments
    flags = []
    imports = {}
    while arguments:
        kind, *arguments = arguments
        if kind == "--flag":
            flag, *arguments = arguments
            flags.append(flag)
        elif kind == "--dep":
            name, olean, server, private, ir_sig, ir, *arguments = arguments
            imports[name] = tuple(Path(path).absolute() for path in (olean, server, private, ir_sig, ir))
        else:
            raise ValueError(f"Unexpected compiler argument {kind}")
    roots = Path(roots) if roots else None
    search_path = [
        roots.absolute().parent / "lib" / package
        for package in roots.read_text().splitlines()
    ] if roots else []
    return lean, Path(source), module, json.loads(setup) if setup else None, Path(output).absolute(), flags, imports, search_path


def module_path(name):
    return Path(*name.split("."))


def stage_imports(stage, imports, audit):
    root = stage / "imports"
    for name, files in imports.items():
        stem = root / module_path(name)
        stem.parent.mkdir(parents=True, exist_ok=True)
        for index, (suffix, source) in enumerate(zip(
            (".olean", ".olean.server", ".olean.private", ".ir.sig", ".ir"), files
        )):
            if audit or index != 2:
                stem.with_suffix(suffix).symlink_to(source)
    return root


def main():
    (param_file,) = sys.argv[1:]
    lean, source, module, setup, output, flags, imports, search_path = parse(
        Path(param_file.removeprefix("@")).read_text().splitlines()
    )
    with tempfile.TemporaryDirectory(dir=output.parent) as temporary:
        stage = Path(temporary)
        search_path.append(stage_imports(stage, imports, audit=setup is None))
        env = {"LEAN_PATH": os.pathsep.join(map(str, search_path)), "PATH": os.defpath}
        relative = module_path(module).with_suffix(".lean") if module else Path("tests") / source.name
        staged_source = stage / relative
        staged_source.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, staged_source)

        if setup is None:
            with output.open("wb") as stdout:
                result = subprocess.run([lean, *flags, str(relative)], cwd=stage, env=env, stdout=stdout)
            if result.returncode:
                sys.stdout.buffer.write(output.read_bytes())
                result.check_returncode()
        else:
            setup["importArts"] = {
                name: [[str(olean), str(server)], [str(ir_sig), str(ir)]]
                for name, (olean, server, _, ir_sig, ir) in imports.items()
            }
            config = stage / "setup.json"
            config.write_text(json.dumps(setup))
            subprocess.run(
                [lean, *flags, "--setup", str(config), "-o", str(output), str(relative)],
                cwd=stage, env=env, check=True,
            )


if __name__ == "__main__":
    main()
