{
  description = "smtp-mail";

  nixConfig = {
    extra-substituters = [
      "https://cache.iog.io"
      "https://cache.zw3rk.com"
      "https://haskell-github-trust.cachix.org"
    ];
    extra-trusted-public-keys = [
      "hydra.iohk.io:f/Ea+s+dFdN+3Y/G+FDgSq+a5NEWhJGzdjvKNGv0/EQ="
      "loony-tools:pr9m4BkM/5/eSTZlkQyRt57Jz7OMBxNSUiMC4FkcNfk="
      "haskell-github-trust.cachix.org-1:vndRPaZXSfAhlBE10HrOEh+8H1IXc633f4iUQ61XO4s="
    ];
  };

  inputs = {
    nixpkgs.follows = "haskell-nix/nixpkgs-unstable";
    haskell-nix.url = "github:input-output-hk/haskell.nix";
  };

  outputs = { self, nixpkgs, haskell-nix, ... }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs {
        inherit system;
        inherit (haskell-nix) config;
        overlays = [ haskell-nix.overlay ];
      };
      project = pkgs.haskell-nix.cabalProject' {
        src = ./.;
        compiler-nix-name = "ghc914";
      };
      certs =
        import "${nixpkgs}/nixos/tests/common/acme/server/snakeoil-certs.nix";
    in {
      checks.${system}.smtp-mail = pkgs.testers.nixosTest {
        name = "smtp-mail";
        nodes.machine = { config, pkgs, ... }: {
          imports = [ "${nixpkgs}/nixos/tests/common/user-account.nix" ];
          services.postfix = {
            enable = true;
            enableSubmission = true;
            enableSubmissions = true;
            settings.main = {
              tlsTrustedAuthorities = "${certs.ca.cert}";
              home_mailbox = "Maildir/";
              mydestination = "localhost, acme.test";
              local_recipient_maps = "";
              myhostname = "acme.test";
              # Postfix strips Bcc headers by default, which would mask
              # smtp-mail leaking them. Keep the rest of the default list.
              message_drop_headers = "content-length, return-path";
              smtpd_tls_chain_files = [
                certs."acme.test".key
                certs."acme.test".cert
              ];
            };
            submissionOptions = {
              smtpd_sasl_auth_enable = "yes";
              smtpd_client_restrictions = "permit";
              milter_macro_daemon_name = "ORIGINATING";
            };
            submissionsOptions = {
              smtpd_sasl_auth_enable = "yes";
              smtpd_client_restrictions = "permit";
              milter_macro_daemon_name = "ORIGINATING";
            };
          };

          security.pki.certificateFiles = [ certs.ca.cert ];

          networking.extraHosts = ''
            127.0.0.1 acme.test
          '';

          environment.systemPackages = [
            project.hsPkgs.integration-test.components.exes.integration-test
          ];
        };

        testScript = ''
          machine.wait_for_unit("postfix.service")
          machine.succeed("integration-test")
          machine.succeed("grep -l '^Subject: Test Plain$' /home/alice/Maildir/new/*")
          machine.succeed("grep -l '^Subject: Test TLS$' /home/alice/Maildir/new/*")
          machine.succeed("grep -l '^Subject: Test STARTTLS$' /home/alice/Maildir/new/*")
          machine.succeed("grep -l '^Subject: Test Bcc$' /home/alice/Maildir/new/*")
          machine.succeed("grep -l '^Subject: Test Bcc$' /home/bob/Maildir/new/*")
          machine.fail("grep -il '^bcc:' /home/alice/Maildir/new/* /home/bob/Maildir/new/*")
          machine.fail("grep -l 'bob@acme.test' /home/alice/Maildir/new/*")
        '';
      };
    };
}
