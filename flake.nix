{
  description = "shva — structured shell and scripting language built in Edva";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    edva.url = "github:edva-lang/edva";
  };

  outputs = { self, nixpkgs, edva }:
    let
      systems = [ "x86_64-linux" "aarch64-linux" ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
    in
    {
      packages = forAllSystems (pkgs:
        let
          edvaPkg = edva.packages.${pkgs.system}.default;
          version = pkgs.lib.strings.trim (builtins.readFile ./VERSION);
        in
        {
          default = pkgs.stdenv.mkDerivation {
            pname = "shva";
            inherit version;
            src = ./.;

            nativeBuildInputs = [
              edvaPkg
              pkgs.clang
            ];

            buildInputs = [
              pkgs.sqlite
            ];

            buildPhase = ''
              runHook preBuild
              export HOME="$(mktemp -d)"
              edva build
              runHook postBuild
            '';

            installPhase = ''
              runHook preInstall
              install -Dm755 shva "$out/bin/shva"
              install -Dm644 shva.1 "$out/share/man/man1/shva.1"
              install -Dm644 README.md "$out/share/doc/shva/README.md"
              install -Dm644 MANUAL.md "$out/share/doc/shva/MANUAL.md"
              install -Dm644 LICENSE "$out/share/doc/shva/LICENSE"
              runHook postInstall
            '';

            meta = with pkgs.lib; {
              description = "Structured shell and scripting language built in Edva";
              homepage = "https://shva.edva.dev/";
              license = licenses.bsd2;
              platforms = systems;
              mainProgram = "shva";
            };
          };
        });

      apps = forAllSystems (pkgs: {
        default = {
          type = "app";
          program = "${self.packages.${pkgs.system}.default}/bin/shva";
        };
      });

      devShells = forAllSystems (pkgs:
        let
          edvaPkg = edva.packages.${pkgs.system}.default;
        in
        {
          default = pkgs.mkShell {
            packages = [
              edvaPkg
              pkgs.clang
              pkgs.sqlite
            ];
          };
        });
    };
}
