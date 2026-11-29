{
  description = "IsoNim-Cocoa — Apple platform renderer via Cocoa/UIKit";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs =
    {
      self,
      nixpkgs,
      flake-utils,
    }:
    flake-utils.lib.eachDefaultSystem (
      system:
      let
        pkgs = import nixpkgs { inherit system; };
        isDarwin = pkgs.lib.hasSuffix "darwin" system;
      in
      {
        devShells.default = pkgs.mkShell {
          packages =
            [
              pkgs.nim
              pkgs.nimble
              pkgs.just
            ]
            ++ pkgs.lib.optionals isDarwin [
              # The VideoToolbox suites (`just test-capture`) check the
              # encoder's H.264 output with an independent decoder from PATH:
              # `test_videotoolbox_round_trip` decodes it with `ffmpeg`,
              # `test_videotoolbox_resize_lifecycle` reads its size with
              # `ffprobe`. `repro.nim` declares the tools for its test edges.
              pkgs.ffmpeg-headless

              # iOS device deployment & Xcode project generation
              pkgs.ios-deploy
              pkgs.xcodegen
            ];

          # The macOS SDK every binary built in this shell links against:
          # AppKit, Foundation, CoreGraphics, CoreText, QuartzCore, WebKit,
          # AVKit and MapKit come from it. It must be a build input: the
          # SDK's setup hook sets SDKROOT / DEVELOPER_DIR only for build
          # inputs, so listed under `packages` (native build inputs) it was
          # ignored and the stdenv's default SDK was linked instead. The
          # snapshot goldens are drawings made by binaries linked against
          # this SDK, so changing it means checking every golden and
          # `GoldenMacosSdk` in `src/isonim_cocoa/testing/snapshots.nim`.
          # https://nixos.org/manual/nixpkgs/stable/#sec-darwin
          buildInputs = pkgs.lib.optionals isDarwin [ pkgs.apple-sdk_15 ];

          shellHook = ''
            echo "isonim-cocoa dev shell — nim $(nim --version 2>&1 | head -1)"
          '';
        };
      }
    );
}
