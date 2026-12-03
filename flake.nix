{
  description = "Shared suite Nix dependencies and Bazel worker infrastructure";

  inputs = {
    cosmic-ray-src = { url = "github:sixty-north/cosmic-ray/master"; flake = false; };
    exit-codes-src = { url = "github:sixty-north/exit-codes/master"; flake = false; };
    nixpkgs.url = "github:NixOS/nixpkgs/master";
    lean4-nix = {
      url = "github:heartpunk/lean4-nix/main";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    rust-overlay = {
      url = "github:oxalica/rust-overlay/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { self, nixpkgs, lean4-nix, rust-overlay, cosmic-ray-src, exit-codes-src, ... }:
    let
      systems = [ "aarch64-darwin" "x86_64-darwin" "aarch64-linux" "x86_64-linux" ];
      forAllSystems = nixpkgs.lib.genAttrs systems;
      angrOverlay = import ./nix/angr;
      cosmicRayOverlay = import ./nix/cosmic-ray { inherit cosmic-ray-src exit-codes-src; };
      pkgsFor = system: import nixpkgs {
        inherit system;
        overlays = [
          (lean4-nix.readToolchainFile {
            toolchain = ./lean-toolchain;
            binary = true;
          })
          rust-overlay.overlays.default
          cosmicRayOverlay
          angrOverlay
        ];
      };
      pythonFor = system:
        let pkgs = pkgsFor system;
        in pkgs.python312.withPackages (ps: [
          ps.angr
          ps.cosmic-ray
          ps.coverage
          ps.hypothesis
          ps.ipython
          ps.pytest
          ps.z3-solver
        ]);
    in {
      overlays.angr = angrOverlay;
      overlays.cosmic-ray = cosmicRayOverlay;

      lib = {
        inherit lean4-nix rust-overlay;
        nixpkgsRevision = nixpkgs.rev or nixpkgs.dirtyRev or "dirty";
        # Clients keep their module graphs; this closure is added to a worker
        # alongside the shared base when the client's profile is selected.
        worker = import ./nix/reapi.nix;
      };

      packages = forAllSystems (system:
        let
          pkgs = pkgsFor system;
          angrBazel = import ./nix/angr/bazel.nix { inherit pkgs; };
        in {
          actionlint = pkgs.actionlint;
          angr-bazel-cffi-python = angrBazel.cffiPython;
          angr-bazel-nanobind = angrBazel.nanobind;
          angr-bazel-protobuf-python = angrBazel.protobufPython;
          angr-bazel-runtime-python = angrBazel.runtimePython;
          angr-python = pythonFor system;
          cosmic-ray = pkgs.python312Packages.cosmic-ray;
          exit-codes = pkgs.python312Packages.exit-codes;
        } // nixpkgs.lib.optionalAttrs (system == "x86_64-linux") (import ./nix/buildbuddy-worker.nix {
          inherit pkgs;
          python = pythonFor system;
        }));

      devShells = forAllSystems (system:
        let
          pkgs = pkgsFor system;
          python = pythonFor system;
          angrBazel = import ./nix/angr/bazel.nix { inherit pkgs; };
        in {
          default = pkgs.mkShell {
            IFRL_ANGR_ENVIRONMENT = "${python}";
            IFRL_AST_GREP = "${pkgs.ast-grep}/bin/ast-grep";
            IFRL_TREE_SITTER_LEAN_PARSER = "${pkgs.tree-sitter-grammars.tree-sitter-lean}/parser";
            packages = [
              pkgs.ast-grep
              pkgs.bashInteractive
              pkgs.git
              pkgs.jujutsu
              pkgs.lean
              pkgs.ruff
              pkgs.rust-bin.stable."1.95.0".default
              pkgs.tree-sitter-grammars.tree-sitter-lean
              pkgs.z3
              python
              (import ./nix/bazel.nix { inherit pkgs; })
            ];
          };
          angr = pkgs.mkShell {
            IFRL_ANGR_BAZEL_CFFI_PYTHON = "${angrBazel.cffiPython}/bin/python3.12";
            IFRL_ANGR_BAZEL_PROTOBUF_PYTHON = "${angrBazel.protobufPython}/bin/python3.12";
            IFRL_ANGR_BAZEL_CPP = "${pkgs.stdenv.cc}/bin/cpp";
            IFRL_ANGR_BAZEL_NANOBIND = "${angrBazel.nanobind}/${pkgs.python312.sitePackages}/nanobind";
            IFRL_ANGR_BAZEL_PYTHON_INCLUDE = "${pkgs.python312}/include/python3.12";
            IFRL_ANGR_CARGO = "${pkgs.cargo}/bin/cargo";
            IFRL_ANGR_RUSTC = "${pkgs.rustc}/bin/rustc";
            IFRL_ANGR_Z3_LIB = "${pkgs.lib.getLib pkgs.z3}/lib";
            packages = [ pkgs.git (import ./nix/bazel.nix { inherit pkgs; }) ];
          };
        });
    };
}
