{
  description = "Ruddy Petrel - virtual 8086 single-board computer booting FOCAL/86";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs = { self, nixpkgs }:
    let
      systems = [ "x86_64-linux" "aarch64-linux" "x86_64-darwin" "aarch64-darwin" ];
      forAllSystems = nixpkgs.lib.genAttrs systems;
    in
    {
      packages = forAllSystems (system:
        let
          pkgs = import nixpkgs { inherit system; };
          dotnet = pkgs.dotnetCorePackages;
        in
        {
          # The emulator / operator console.
          default = dotnet.buildDotnetModule {
            pname = "ruddy-petrel";
            version = "0.1.0";
            src = self;

            projectFile = "Ruddy/Ruddy.csproj";
            nugetDeps = [ ];

            dotnet-sdk = dotnet.sdk_8_0;
            dotnet-runtime = dotnet.runtime_8_0;

            executables = [ "ruddy" ];
            doCheck = false;

            meta = {
              description = "Virtual 8086 single-board computer from an alternate 1978, booting directly into FOCAL/86";
              mainProgram = "ruddy";
            };
          };

          # The diagnostic ROM, assembled with NASM into a flat
          # 64 KiB image for physical F0000-FFFFF.
          rom = pkgs.stdenv.mkDerivation {
            pname = "ruddy-petrel-rom";
            version = "0.1.0";
            src = self;
            nativeBuildInputs = [ pkgs.nasm pkgs.gnumake ];
            buildPhase = ''
              make -C rom diag.rom focal.rom
            '';
            installPhase = ''
              mkdir -p $out/share/ruddy-petrel
              cp rom/diag.rom rom/focal.rom $out/share/ruddy-petrel/
            '';
            meta.description = "Ruddy Petrel diagnostic ROM (64 KiB, NASM)";
          };
        });

      apps = forAllSystems (system: {
        default = {
          type = "app";
          program = "${self.packages.${system}.default}/bin/ruddy";
        };
      });

      devShells = forAllSystems (system:
        let
          pkgs = import nixpkgs { inherit system; };
        in
        {
          # Everything ./build.sh needs: .NET 8 SDK, NASM, make, python3.
          default = pkgs.mkShell {
            packages = [
              pkgs.dotnetCorePackages.sdk_8_0
              pkgs.nasm
              pkgs.gnumake
              pkgs.python3
            ];
          };
        });
    };
}
