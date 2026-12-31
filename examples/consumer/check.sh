#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Build and run the getting-started application outside the source tree.
# usage: [KEEP_APP=1] check.sh gprbuild|alire TOOL     (from the repository root)
# TOOL is the gprbuild or alr command. The new directory has the layout the
# guide describes: the application beside a checkout named
# ada-market-framework, here a symbolic link. The directory is removed after a
# successful run. After a failure, or with KEEP_APP=1, it stays and its name is
# printed.
set -eu
framework=$(pwd)
[ -f "$framework/gpr/market_framework.gpr" ] || { echo "run from the repository root" >&2; exit 2; }
case ${1:-} in
   gprbuild|alire) ;;
   *) echo "unknown build: ${1:-}" >&2; exit 2 ;;
esac
work=$(mktemp -d)
trap 'echo "getting-started application kept: $work/first_app"' EXIT
cp -R "$framework/examples/consumer" "$work/first_app"
ln -s "$framework" "$work/ada-market-framework"
cd "$work/first_app"
if [ "$1" = gprbuild ]; then
   # Nothing but PATH and the project path is inherited.
   env -i PATH="$PATH" HOME="$work" GPR_PROJECT_PATH=../ada-market-framework/gpr \
      $2 -q -p -j0 -P first_app.gpr
else
   # Alire alone must find the framework's projects.
   unset GPR_PROJECT_PATH
   $2 -n build
fi
env -i ./bin/first_app > result.txt
diff -u expected.txt result.txt
echo "getting-started application passed ($1)"
if [ "${KEEP_APP:-}" != 1 ]; then
   cd "$framework"
   # Remove the link itself first. If that fails, the script stops here, so the
   # recursive removal never meets a path into the checkout.
   rm "$work/ada-market-framework"
   rm -rf "$work"
   trap - EXIT
fi
