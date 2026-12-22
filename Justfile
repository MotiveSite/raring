# Recipes enter the pinned Connect IQ shell from flake.nix unless direnv or `nix develop` already did.
nix := if env("IN_NIX_SHELL", "") == "" { "nix develop --no-update-lock-file " + justfile_directory() + " -c" } else { "" }

# List the recipes
default:
    @just --list

# The full check against origin/main: privacy guards, Connect IQ tests, signed builds and the simulator
check *args:
    scripts/checks --base "${CHECKS_BASE:-origin/main}" {{args}}

# The check without the signed-package simulator smoke and screenshots
check-quick *args:
    scripts/checks --quick --base "${CHECKS_BASE:-origin/main}" {{args}}

# Build signed test packages of the app and the face, for example `just build fenix9prosolar47mm`
build device="fenix9prosolar47mm":
    {{nix}} scripts/heavy --memory-gb 2 scripts/watch-build.sh raring-app {{device}}
    {{nix}} scripts/heavy --memory-gb 2 scripts/watch-build.sh raring-face {{device}}

# Check the static website in site/
site-check:
    python3 -I scripts/check-site.py

# Serve site/ for a look: `just site-preview`, or give the address to bind and a port
site-preview host="127.0.0.1" port="4174":
    python3 -m http.server {{port}} --bind {{host}} --directory site
