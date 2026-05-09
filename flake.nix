{
  description = "Knowledge Engine packages and container image";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts";
  };

  outputs = inputs@{ flake-parts, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];

      perSystem = { self', pkgs, lib, system, ... }:
        let
          python = pkgs.python3;
          py = python.pkgs;

          memvidVersion = "2.0.159";
          memvidWheel = {
            x86_64-linux = {
              url = "https://files.pythonhosted.org/packages/ba/a0/3c13cd9906459d3841ec2a3e0ee403a68ac5a0bfc0140b52bae2922bf113/memvid_sdk-2.0.159-cp38-abi3-manylinux_2_35_x86_64.whl";
              hash = "sha256-XwwmwrtJ4h6mKzpoB0wxPY9a9ZBUXhyn7wa3igZqsmk=";
            };
            aarch64-linux = {
              url = "https://files.pythonhosted.org/packages/83/e4/bdd373843db0bce35aef482a6ddf04f9e9454c4030505d6fc7cbba2de86f/memvid_sdk-2.0.159-cp38-abi3-manylinux_2_28_aarch64.whl";
              hash = "sha256-EEosu+Ak93RMuVoiYst+MqMxuo6r1zqDxi5wP/oNuh0=";
            };
          }.${system};

          memvid = py.buildPythonPackage {
            pname = "memvid-sdk";
            version = memvidVersion;
            format = "wheel";
            src = pkgs.fetchurl memvidWheel;
            propagatedBuildInputs = [ py.typing-extensions ];
            nativeBuildInputs = lib.optionals pkgs.stdenv.isLinux [ pkgs.autoPatchelfHook ];
            buildInputs = lib.optionals pkgs.stdenv.isLinux [
              pkgs.stdenv.cc.cc.lib
              pkgs.zlib
            ];
            doCheck = false;
            pythonImportsCheck = [ "memvid_sdk" ];
          };

          voyageai = py.buildPythonPackage rec {
            pname = "voyageai";
            version = "0.3.7";
            format = "pyproject";
            src = pkgs.fetchPypi {
              inherit pname version;
              hash = "sha256-gmzZf5ciP0K1urxcRZycgPOoIVzlwOAHsLJ2VQ95DSQ=";
            };
            nativeBuildInputs = [ py.poetry-core ];
            propagatedBuildInputs = with py; [
              aiohttp
              aiolimiter
              ffmpeg-python
              langchain-text-splitters
              numpy
              pillow
              pydantic
              requests
              tenacity
              tokenizers
            ];
            doCheck = false;
            pythonImportsCheck = [ "voyageai" ];
          };

          runtimeTools = with pkgs; [
            bash
            coreutils
            curl
            fd
            findutils
            gawk
            git
            gnugrep
            gnused
            jq
            ripgrep
          ];

          mkKnowledgeEngine = { full ? false }:
            let
              pythonEnv = python.withPackages (ps:
                [
                  memvid
                  ps.portalocker
                ]
                ++ lib.optionals full [
                  ps.cohere
                  ps.google-generativeai
                  ps.openai
                  ps.pymupdf
                  ps.sentence-transformers
                  voyageai
                ]);
              appDir = "$out/share/knowledge-engine";
              runtimePath = lib.makeBinPath runtimeTools;
              pname = if full then "knowledge-engine-full" else "knowledge-engine";
            in
            pkgs.stdenvNoCC.mkDerivation {
              inherit pname;
              version = "0.1.0";
              src = lib.cleanSource ./.;

              installPhase = ''
                runHook preInstall

                mkdir -p ${appDir} $out/bin
                cp -R \
                  __init__.py \
                  bridge.py \
                  bridge_config.py \
                  demo \
                  LICENSE \
                  monthly-summary-config.json \
                  README.md \
                  scripts \
                  server.py \
                  ui.html \
                  wiki \
                  ${appDir}/
                chmod +x ${appDir}/scripts/*.sh

                cat > $out/bin/knowledge-engine <<'EOF'
                #!@shell@
                export PATH="@runtimePath@''${PATH:+:$PATH}"
                export PYTHONPATH="@appDir@''${PYTHONPATH:+:$PYTHONPATH}"
                export KNOWLEDGE_ENGINE_HOME="''${KNOWLEDGE_ENGINE_HOME:-$PWD}"
                cd @appDir@
                exec @python@ -m bridge "$@"
                EOF

                cat > $out/bin/knowledge-engine-server <<'EOF'
                #!@shell@
                export PATH="@runtimePath@''${PATH:+:$PATH}"
                export PYTHONPATH="@appDir@''${PYTHONPATH:+:$PYTHONPATH}"
                export KNOWLEDGE_ENGINE_HOME="''${KNOWLEDGE_ENGINE_HOME:-$PWD}"
                cd @appDir@
                exec @python@ -m server "$@"
                EOF

                substituteInPlace $out/bin/knowledge-engine \
                  --replace-fail @shell@ ${pkgs.runtimeShell} \
                  --replace-fail @runtimePath@ ${runtimePath} \
                  --replace-fail @appDir@ ${appDir} \
                  --replace-fail @python@ ${pythonEnv}/bin/python
                substituteInPlace $out/bin/knowledge-engine-server \
                  --replace-fail @shell@ ${pkgs.runtimeShell} \
                  --replace-fail @runtimePath@ ${runtimePath} \
                  --replace-fail @appDir@ ${appDir} \
                  --replace-fail @python@ ${pythonEnv}/bin/python

                chmod +x $out/bin/knowledge-engine $out/bin/knowledge-engine-server

                runHook postInstall
              '';

              passthru = {
                inherit pythonEnv runtimeTools;
              };

              meta = {
                description = "Fusion knowledge management: LLM Wiki plus Memvid memory layer";
                license = lib.licenses.mit;
                mainProgram = "knowledge-engine";
                platforms = [ "x86_64-linux" "aarch64-linux" ];
              };
            };
        in
        {
          packages = rec {
            inherit memvid;
            knowledge-engine = mkKnowledgeEngine { };
            knowledge-engine-full = mkKnowledgeEngine { full = true; };
            knowledge-engine-image = pkgs.dockerTools.buildLayeredImage {
              name = "knowledge-engine";
              tag = "latest";
              contents = [
                knowledge-engine-full
                pkgs.fakeNss
              ];
              config = {
                Cmd = [ "${knowledge-engine-full}/bin/knowledge-engine-server" ];
                Env = [
                  "KNOWLEDGE_ENGINE_HOME=/data"
                  "KNOWLEDGE_ENGINE_HOST=0.0.0.0"
                  "KNOWLEDGE_ENGINE_PORT=3141"
                  "PATH=${knowledge-engine-full}/bin:${lib.makeBinPath runtimeTools}"
                ];
                ExposedPorts = {
                  "3141/tcp" = { };
                };
                WorkingDir = "/data";
              };
            };
            default = knowledge-engine-full;
          };

          apps = {
            knowledge-engine = {
              type = "app";
              program = "${self'.packages.knowledge-engine}/bin/knowledge-engine";
            };
            knowledge-engine-server = {
              type = "app";
              program = "${self'.packages.knowledge-engine-full}/bin/knowledge-engine-server";
            };
            default = self'.apps.knowledge-engine;
          };

          devShells.default = pkgs.mkShell {
            packages = [
              self'.packages.knowledge-engine-full.passthru.pythonEnv
            ] ++ runtimeTools;
            shellHook = ''
              export KNOWLEDGE_ENGINE_HOME="''${KNOWLEDGE_ENGINE_HOME:-$PWD}"
            '';
          };
        };
    };
}
