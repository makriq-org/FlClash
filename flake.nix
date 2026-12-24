{
  description = "FlClash Android fork development environment";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
  };

  outputs = { self, nixpkgs }:
    let
      supportedSystems = [
        "x86_64-linux"
        "aarch64-linux"
        "x86_64-darwin"
        "aarch64-darwin"
      ];
      forAllSystems = nixpkgs.lib.genAttrs supportedSystems;
    in
    {
      devShells = forAllSystems (system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        {
          default = pkgs.mkShell {
            nativeBuildInputs = with pkgs; [
              pkg-config
            ];

            buildInputs = with pkgs; [
              flutter
              rustc
              cargo
              rustfmt
              clippy
              go
              jdk17
              python3
              yq-go
              jq
              git
              curl
            ] ++ lib.optionals stdenv.hostPlatform.isLinux [
              gtk3
              glib
            ];

            JAVA_HOME = "${pkgs.jdk17}";
            RUST_BACKTRACE = "1";

            shellHook = ''
              echo "FlClash devShell (Flutter $(flutter --version 2>/dev/null | head -n1 | awk '{print $2}'), Go $(go version | awk '{print $3}'), Rust $(rustc --version | awk '{print $2}'))"
            '';
          };
        });
    };
}
