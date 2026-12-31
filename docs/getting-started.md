# Getting started

This guide takes you from an empty machine to a program of your own that uses the
framework. Everything in it runs offline once the tools are installed, uses invented
prices, and needs no account, credential or market data.

## What you need

| Way of building | Tools | What it builds |
| --- | --- | --- |
| Debian packages | Debian 13 with `git`, `gnat`, `gprbuild` and `make`; `python3` to check the examples | The inspector and every library that needs no Sparrow crate: data types, indicators, replay, strategies, backtests, optimization and validation |
| Alire | Alire 2.1.1 with `gnat_native` 14.2.1 and `gprbuild` 25.0.1, plus the development files of libcurl, SQLite and OpenSSL | Everything, including SQLite storage, collection and the local services |

The project is written in Ada 2022 and tested with GNAT 14 on x86-64 Linux. Other compilers
and systems are not tested. Start with the Debian packages if you only want to learn the
libraries. Take Alire if you want to store data in SQLite, which the two
[research tutorials](tutorial-daily.md) do.

## Build and run it for the first time

### With Debian packages

```sh
sudo apt-get update
sudo apt-get install --no-install-recommends git gnat gprbuild make python3
git clone https://github.com/zackboll/ada-market-framework.git
cd ada-market-framework
make test
make demo
```

`make test` builds the core library and runs its tests. `make demo` builds the `market`
inspector and validates a small synthetic dataset. It ends with a summary that starts with
the number of bars.

### With Alire

Install Alire and the system packages as the
[README describes](https://github.com/zackboll/ada-market-framework/blob/main/README.md#build-with-alire-recommended),
then select the tested tools and build:

```sh
git clone https://github.com/zackboll/ada-market-framework.git
cd ada-market-framework
alr toolchain --select gnat_native=14.2.1 gprbuild=25.0.1
alr toolchain --select --local gnat_native=14.2.1 gprbuild=25.0.1
alr update
alr build
alr exec -- make test
alr exec -- make demo
```

Selecting and updating need network access; building and testing afterwards do not.
Alire does not add its compiler to your shell's `PATH`. Without the Debian packages `gnat` and
`gprbuild`, a plain `make` or `gprbuild` command therefore stops because `gprbuild` is not found:

| Command | With Debian packages | With Alire |
| --- | --- | --- |
| Make targets | `make test` | `alr exec -- make test` |
| GPRbuild itself | `gprbuild -p -P gpr/market_cli.gpr` | `alr exec -- gprbuild -p -P gpr/market_cli.gpr` |
| Alire's own commands | Not available | `alr build` |
| Programs already built | `./build/bin/market` | `./build/bin/market` |

Other guides often show the plain `make` command. With Alire, put `alr exec --` in front of it.

## Run the compiled examples

Every program on the [examples pages](example-bar.md) is compiled and its output compared
on every change. Run them all, then one of them. With Debian packages:

```sh
make test-examples
./build/bin/example_bar
```

With Alire, which also builds the examples that use SQLite:

```sh
alr exec -- make test-examples
alr exec -- make test-examples-storage
./build/bin/example_bar
```

## Find your way around

| Directory | Contents |
| --- | --- |
| `gpr/` | All project files that other projects import |
| `src/` | Core types: bars, timestamps, the CSV fixture format |
| `indicators/`, `replay/`, `strategies/`, `backtest/`, `optimization/`, `validation/` | The research libraries, each with its `src/` and `tests/` |
| `storage/`, `sync/`, `providers/` | SQLite storage, gap planning and the Alpaca collector |
| `services/`, `web/`, `app/` | Local services, browser terminals and command-line programs |
| `deploy/` | The systemd unit and the OpenBao example |
| `examples/` | Example programs, their data and the application below |
| `docs/` | These guides |
| `build/` | Everything generated; Git ignores it |

Run `make`, `alr` and `gprbuild` from the repository root, with the prefix `alr exec --` for `make`
and `gprbuild` if you use Alire.

## Choose a project file

Your project imports one library project, and GPRbuild finds the others it needs. Import the
smallest one that has what you want:

| You want to | Import | Needs Alire |
| --- | --- | --- |
| Create and validate bars | `market_framework.gpr` | No |
| Compute indicators | `market_indicators.gpr` | No |
| Replay history and write strategies | `market_strategies.gpr` | No |
| Simulate a portfolio | `market_backtest.gpr` | No |
| Sweep parameters and validate | `market_validation.gpr` | No |
| Store bars in SQLite | `market_storage.gpr` | Yes |
| Replay from SQLite | `market_replay_sqlite.gpr` | Yes |

[Choosing a library](library-selection.md) covers all thirteen libraries, the packages in
them and what each one brings along.

## Write your own program

Keep your program outside the framework's source tree. The commands below create this
layout:

```
~/work/
  ada-market-framework/     the framework, unchanged
  first_app/
    alire.toml              only for Alire
    first_app.gpr
    src/first_app.adb
```

You can copy the finished application from the directory `examples/consumer`
([`first_app.adb`](https://github.com/zackboll/ada-market-framework/blob/main/examples/consumer/src/first_app.adb))
or type the three files. The project file names the library and nothing else about the
framework:

```text
with "market_indicators.gpr";

project First_App is
   for Languages use ("Ada");
   for Source_Dirs use ("src");
   for Object_Dir use "obj";
   for Exec_Dir use "bin";
   for Create_Missing_Dirs use "True";
   for Main use ("first_app.adb");

   package Compiler is
      for Default_Switches ("Ada") use ("-gnat2022", "-gnata", "-gnatwa", "-g");
   end Compiler;
end First_App;
```

The program averages three closes and then tries to create an impossible bar:

```ada
--  SPDX-License-Identifier: Apache-2.0

--  First program outside the framework: average the closes of three invented
--  bars, then let a rejected bar show how errors arrive.

with Ada.Text_IO; use Ada.Text_IO;
with Market.Bars;
with Market.Indicators.SMA;

procedure First_App is
   use Market.Bars;

   function Day (Number : Positive; Close : Price) return Bar is
     (Create
        (Symbol       => "DEMO",
         Timestamp    => "2024-01-0" & Integer'Image (Number) (2) & "T00:00:00Z",
         Opening      => Close,
         High         => Close + 0.50,
         Low          => Close - 0.50,
         Closing      => Close,
         Trade_Volume => 100.0,
         Source       => Synthetic,
         Feed         => Synthetic_Feed,
         Adjustment   => Raw));

   Average : Market.Indicators.SMA.State;
begin
   Market.Indicators.SMA.Initialize (Average, Period => 3);
   for Number in 1 .. 3 loop
      Market.Indicators.SMA.Update (Average, Day (Number, Price (10 * Number)));
      Put_Line ("day" & Number'Image & ", average ready: "
                & Market.Indicators.SMA.Is_Ready (Average)'Image);
   end loop;
   Put_Line ("average close:"
             & Integer (Market.Indicators.SMA.Current (Average).Amount)'Image);

   Market.Indicators.SMA.Update (Average, Day (4, 0.25));
exception
   when Invalid_Bar =>
      Put_Line ("a bar with a negative low was rejected");
end First_App;
```

A bar is checked when it is created. [`Market.Bars.Create`](api:Market.Bars.Create) raises
`Invalid_Bar` for the last one, because its low would be negative, and nothing is repaired
or rounded for you. The indicator has no value until it has seen three closes, so the
program asks `Is_Ready` first.

Start in a new directory that is not inside the checkout from the steps above. This block clones the
framework again beside your application; you can move the first checkout here instead:

```sh
mkdir -p ~/work
cd ~/work
git clone https://github.com/zackboll/ada-market-framework.git
cp -R ada-market-framework/examples/consumer first_app
```

Then build it in one of the following two ways.

### Build it with GPRbuild

This way needs the Debian packages `gnat` and `gprbuild`. If you installed only Alire, go on to the
next section. `GPR_PROJECT_PATH` tells GPRbuild where the imported project files are:

```sh
cd ~/work/first_app
export GPR_PROJECT_PATH="$PWD/../ada-market-framework/gpr"
gprbuild -p -P first_app.gpr
./bin/first_app
```

The framework's own objects go to `ada-market-framework/build`, so that checkout must be
writable. Its sources are not changed.

### Build it with Alire

This way needs no other compiler. `alr build` uses Alire's own tools and sets the project path for
you. The manifest pins the framework to the neighbouring checkout:

```text
name = "first_app"
description = "First program that uses the Ada market framework"
version = "0.1.0-dev"
licenses = "Apache-2.0"
maintainers = ["Your Name <you@example.com>"]
maintainers-logins = ["your-login"]
project-files = ["first_app.gpr"]
executables = ["first_app"]
auto-gpr-with = false

[configuration]
disabled = true

[[depends-on]]
market_framework = "*"

[[pins]]
market_framework = { path = "../ada-market-framework" }
```

```sh
cd ~/work/first_app
unset GPR_PROJECT_PATH
alr build
./bin/first_app
```

To build without a neighbouring checkout, pin a commit instead of a path. Alire then
downloads exactly that revision. Replace the pin with this line and put the full commit
hash in it:

```
market_framework = { url = "https://github.com/zackboll/ada-market-framework.git", commit = "FULL_COMMIT_HASH" }
```

The framework is not in the Alire index and has no stable release yet, so a commit pin is
the way to keep a build reproducible.

### What it prints

```text
day 1, average ready: FALSE
day 2, average ready: FALSE
day 3, average ready: TRUE
average close: 20
a bar with a negative low was rejected
```

`make test-getting-started` builds this application in a new directory outside the source
tree, with GPRbuild and an otherwise empty environment, and compares this output.
`make test-getting-started-alire` builds it with Alire, which has to find the framework from the
manifest alone. That target calls `alr` itself and needs no prefix; with Alire, the first one is
`alr exec -- make test-getting-started`. Both remove the directory after success. Add `KEEP_APP=1` to
keep it; after a failure it always stays, and its name is printed.

## Where to go next

- Follow the [daily research tutorial](tutorial-daily.md) from a CSV file to a validated
  strategy. The [minute tutorial](tutorial-minute.md) covers what changes within a day.
- Read the [architecture](architecture.md) for the order in which a simulation runs, and
  [extending the framework](extending.md) before you write a strategy or an adapter.
- If a build or a program fails, look it up in [troubleshooting](troubleshooting.md).
