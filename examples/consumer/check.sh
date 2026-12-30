#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Build and run the getting-started application outside the source tree.
# usage: check.sh gprbuild|alire TOOL     (from the repository root)
# TOOL is the gprbuild or alr command. The new directory has the layout the
# guide describes: the application beside a checkout named
# ada-market-framework. It is kept for inspection and its name is printed.
set -eu
framework=$(pwd)
[ -f "$framework/gpr/market_framework.gpr" ] || { echo "run from the repository root" >&2; exit 2; }
work=$(mktemp -d)
echo "getting-started application: $work/first_app"
cp -R "$framework/examples/consumer" "$work/first_app"
ln -s "$framework" "$work/ada-market-framework"
cd "$work/first_app"
case $1 in
   gprbuild)
      # Nothing but PATH and the project path is inherited.
      env -i PATH="$PATH" HOME="$work" GPR_PROJECT_PATH=../ada-market-framework/gpr \
         $2 -q -p -j0 -P first_app.gpr ;;
   alire)
      # Alire alone must find the framework's projects.
      unset GPR_PROJECT_PATH
      $2 -n build ;;
   *) echo "unknown build: $1" >&2; exit 2 ;;
esac
env -i ./bin/first_app > result.txt
diff -u expected.txt result.txt
echo "getting-started application passed ($1)"
