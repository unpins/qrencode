{
  description = "qrencode (QR code generator CLI) as a single self-contained binary";

  nixConfig = {
    extra-substituters = [ "https://unpins.cachix.org" ];
    extra-trusted-public-keys = [ "unpins.cachix.org-1:DDaShjbZ8VvcqxeTcAU3kV9vxZQBlyb7V/uLBHfTynI=" ];
  };

  inputs.unpins-lib.url = "github:unpins/nix-lib";

  # Single program upstream (`qrencode`). darwin re-adds `--disable-shared`
  # and Windows takes the binary-stdio patch (both below). The upstream suite
  # only builds with `--with-tests`, which changes the libqrencode that ships,
  # so it runs in an unshipped sibling: `checks.<system>.upstream-suite`.
  #
  # darwin: mkStandaloneFlake's filterEnableStaticOnDarwin strips the Nix-level
  # `--disable-shared`, so libtool builds a `libqrencode.4.dylib` and the engine
  # linker chokes on the ELF `-soname`/`-platform_version` it emits. Re-add
  # `--disable-shared` via the bash configureFlagsArray (invisible to that filter)
  # so libtool stays static and the self-fold captures libqrencode.a. Same dodge
  # as xmllint/jq/tmux/file.
  outputs = { self, unpins-lib }:
    let ulib = unpins-lib.lib; in
    {
      checks = builtins.mapAttrs
        (_: ps: { upstream-suite = ps.default.upstreamSuite; })
        (builtins.removeAttrs self.packages [ "x86_64-darwin" "aarch64-darwin" ]);
    } //
    ulib.mkStandaloneFlake {
      inherit self;
      name = "qrencode";
      smoke = [ "--version" ];
      smokePattern = "^qrencode version [0-9]+\\.[0-9]+";

      # Build via the unpin-llvm engine + emit a bitcode multicall module.
      engine = "unpin-llvm";
      multicall = {
        # The `.exe` on the engine too, not the nixpkgs mingw-gcc cross.
        windows = true;
        programs = [{ name = "qrencode"; }];
      };
      build = pkgs:
        pkgs.pkgsStatic.qrencode.overrideAttrs (old:
          {
            # The upstream suite, as a sibling that is never shipped (see the
            # header): `nix build .#checks.<system>.upstream-suite`. nixpkgs'
            # passthru.tests REPLACES configureFlags, dropping --disable-shared.
            passthru = (old.passthru or { }) // {
              upstreamSuite = (pkgs.pkgsStatic.qrencode.overrideAttrs (o: {
                configureFlags = (o.configureFlags or [ ]) ++ [ "--with-tests" ];
                doCheck = true;
              }));
            };
          } // pkgs.lib.optionalAttrs pkgs.stdenv.hostPlatform.isDarwin {
            preConfigure = (old.preConfigure or "") + ''
              configureFlagsArray+=("--disable-shared")
            '';
          });
      # Windows: the CRT opens the standard streams in text mode, which mangled
      # both directions -- `-o -` wrote a PNG whose LF bytes had become CRLF
      # (not a PNG at all), and `-r FILE` / stdin dropped every CR and stopped
      # at the first 0x1A, so the same input file encoded to a different QR
      # code than on Linux. Both measured on Windows 10, both fixed by the
      # patch. Thread safety: upstream probes `-lpthread`, which mingw only
      # has with winpthreads among the inputs; without it the probe said no.
      windowsBuild = pkgs:
        let cross = ulib.mingwStaticCross pkgs; in
        cross.qrencode.overrideAttrs (old: {
          patches = (old.patches or [ ]) ++ [ ./qrencode-windows-binary-io.patch ];
          buildInputs = (old.buildInputs or [ ]) ++ [ cross.windows.pthreads ];
        });
    };
}
