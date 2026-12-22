CC = em++
# -MMD -MP: emit the header dependencies picked up below, so editing a header
# rebuilds what includes it. Nearly every file here includes all.h, which
# reaches most of the others, so without this a header edit is silently
# ignored and the link fails - or worse, does not.
# -I.: compat/assets.cpp reaches the game data as #embed "data/<name>.bin", which
# is resolved from here rather than from the including file's directory.
# -fwasm-exceptions: the WebAssembly exception proposal rather than Emscripten's
# JS-based unwinding, which is a size and speed cost on every call. There is one
# throw in the whole game - speedrun::Stopped, unwinding out of a level when a
# recording is finished with it - and main() is the only thing that catches.
# -sWASM_LEGACY_EXCEPTIONS=0: emit the standardised try_table rather than the
# superseded try, which browsers now warn about on every load. Both are a
# compile and link setting, so both appear in LDFLAGS as well.
CFLAGS = -O2 -std=gnu++26 -flto -msimd128 -MMD -MP -I. -fwasm-exceptions \
         -sWASM_LEGACY_EXCEPTIONS=0
# -sENVIRONMENT=web: this only ever runs in a browser, so drop the node,
# worker and shell startup paths Emscripten emits by default.
# -sEXPORT_ES6: emit mario.mjs as an ES module (a default-exported factory),
# so shell.js can `import` it instead of reaching for a global Module. This
# also implies -sMODULARIZE.
# -lembind: speedrun.cpp reports its events through emscripten::val, and
# registers their payload structs as value_objects so they convert themselves.
LDFLAGS = -sJSPI -Os -flto -fwasm-exceptions -sWASM_LEGACY_EXCEPTIONS=0 \
          -sENVIRONMENT=web -sEXPORT_ES6=1 -lembind \
          -sEXPORTED_FUNCTIONS=_main,_malloc

# The TAS build: the same game, linked with Asyncify instead of JSPI so that a
# suspended game is nothing but linear memory and can be snapshotted - see
# src/tas.h. Emscripten does not support Asyncify alongside the wasm exception
# proposal, and main()'s try wraps every suspension, so these objects are
# compiled without exceptions: the one throw (speedrun::Stopped) is only ever
# raised for a recording the timer finishes, and the TAS build has no timer.
# --js-library: src/tas-runtime.js, which is how the page reaches the few
# registers a snapshot needs alongside the memory.
TAS_CFLAGS = $(filter-out -fwasm-exceptions -sWASM_LEGACY_EXCEPTIONS=0,$(CFLAGS)) \
             -DSM68K_TAS
TAS_LDFLAGS = -sASYNCIFY -Os -flto \
              -sENVIRONMENT=web -sEXPORT_ES6=1 -lembind \
              -sEXPORTED_FUNCTIONS=_main,_malloc \
              --js-library $(SRCDIR)/tas-runtime.js \
              '-sDEFAULT_LIBRARY_FUNCS_TO_INCLUDE=$$tasRuntime'

SRCDIR = src

OUTDIR = dist

# Emscripten links into here rather than straight into $(OUTDIR). Everything is
# minified on its way across, and esbuild will not write over its own input.
BUILDDIR = build

TARGET = $(BUILDDIR)/mario.js
TAS_TARGET = $(BUILDDIR)/mario-tas.js

# esbuild is pinned in package.json, so the shipped bytes do not change under us
# when a new version lands. --ignore-scripts on the install because the binary
# is resolved out of @esbuild/<platform> at run time anyway - the postinstall it
# skips only swaps the launcher shim for that binary.
ESBUILD = ./node_modules/.bin/esbuild

# esbuild strips the types out of the speedrun module without ever looking at
# them; tsc is the thing that checks them. Both come from the one npm ci below.
TSC = ./node_modules/.bin/tsc

# The timer is several modules, and reaches the page as one file: esbuild
# bundles it, so the hashed-filename scheme in tools/mkdist.py still has a
# single leaf to name rather than a graph of imports to rewrite.
SPEEDRUN = $(wildcard speedrun/*.ts)

# The practice panel, which is one file rather than a directory: it has one
# consumer, no state to keep between sessions and nothing to share.
PRACTICE = practice.ts

# TAS movie playback on the game page, which is one file too, but reads movies
# with the TAS page's own parser, so it is bundled rather than only stripped.
PLAYBACK = playback.ts

# The data page's script: the run history read back and added up. Its own
# directory, bundled like the timer, whose modules it imports; data/ would be
# the obvious name and is already the game's converted blobs.
ANALYSIS = $(wildcard analysis/*.ts)

# The routing page's script, and the worker it runs the route search on - a
# second entry point, bundled on its own, because a worker is loaded by URL
# rather than imported. It reads the run history the way the data page does,
# and imports from there.
ROUTING = $(wildcard routing/*.ts)

# The TAS page's script: a movie, the game it plays on and the editor for it.
# It loads the TAS build of the game by URL rather than importing it, the way
# the routing page loads its worker, so esbuild leaves the build alone.
TAS = $(wildcard tas/*.ts)

# The route search itself, which is Rust: a crate of its own under
# routing/search, built to wasm for the worker to load. --locked holds it to
# the versions in Cargo.lock, as npm ci holds esbuild to package-lock.json.
# The target is `rustup target add wasm32-unknown-unknown`.
SEARCH_CRATE = routing/search
SEARCH = $(SEARCH_CRATE)/Cargo.toml $(SEARCH_CRATE)/Cargo.lock \
         $(wildcard $(SEARCH_CRATE)/src/*.rs)
SEARCH_WASM = $(SEARCH_CRATE)/target/wasm32-unknown-unknown/release/routing_search.wasm

# Wasm features past rustc's defaults. The routing page loads the search only
# where the game itself would run - JSPI and Temporal - and every browser with
# both has these. Left out: relaxed-simd, whose results may differ between
# machines, which a route search has no business doing; and wide-arithmetic
# and fp16, which no browser ships. exception-handling and gc change nothing
# for a crate that aborts on panic and has no GC types, so they are left out
# too. Given to cargo for the wasm target alone, so the native golden check
# is built as it was.
SEARCH_FEATURES = +simd128,+tail-call,+extended-const

# Written by that check, which has nothing else to show for itself.
TYPECHECK = .typecheck-stamp

# What is served is built in one pass by tools/mkdist.py, which minifies each
# file and renames it to carry a hash of its contents - see the comment at the
# top of that script for why, and for the order it has to work in. Those names
# cannot be make targets: they are not known until the bytes being hashed
# exist. This stamp is what make tracks in their place.
DIST = .dist-stamp

NAMES = main.cpp enemies.cpp gameloop.cpp items.cpp player.cpp render.cpp \
        scankeys.cpp shells.cpp custom.cpp objects.cpp flying.cpp smallgames.cpp \
        bounch.cpp map.cpp titlescreen.cpp text.cpp rle.cpp level.cpp savegame.cpp \
        stringcopy.cpp error.cpp bosses.cpp gfx.cpp speedrun.cpp \
        practice.cpp \
        compat/assets.cpp compat/tilemap.cpp compat/extgraph.cpp \
        compat/graph.cpp compat/font_data.cpp compat/gray.cpp

SRCS = $(addprefix $(SRCDIR)/,$(NAMES))
HDRS = $(wildcard $(SRCDIR)/*.h $(SRCDIR)/compat/*.h)

# Objects land beside their sources, so $(SRCDIR)/compat already exists and
# the %.o: %.cpp rule needs no per-directory handling.
OBJS = $(SRCS:.cpp=.o)
DEPS = $(OBJS:.o=.d)

# The TAS build's objects, compiled from the same sources with TAS_CFLAGS, plus
# the one file only it has. Kept under $(BUILDDIR) rather than beside their
# sources, where the shipped build's objects already are.
TAS_OBJDIR = $(BUILDDIR)/tas
TAS_OBJS = $(addprefix $(TAS_OBJDIR)/,$(NAMES:.cpp=.o) tas.o)
DEPS += $(TAS_OBJS:.o=.d)

.PHONY: FORCE all clean data format maps stages typecheck verify-levels

all: speedrun.js practice.js playback.js analysis.js routing.js routing-worker.js \
     routing-search.wasm tas.js tas-worker.js $(DIST)

# The level data's source: JSON under levels/, compiled to the blobs the game
# embeds. See tools/mklevels.py for the format and for why encoding it
# reproduces the shipped bytes exactly.
LEVELS = $(wildcard levels/*.json)

# The level tool's round-trip test: decode the shipped calculator variables,
# encode the result again, and require the original bytes back. It guards the
# assumptions the encoder is built on - the model-dependent record lengths, the
# RLE encoder matching rle.cpp, the fields carried verbatim - any of which
# would otherwise fail silently, because nothing downstream of here bounds-
# checks a level.
#
# It reads calc-data/ and never looks at levels/, which is what makes it safe
# to run on every build: it stays true after a level is deliberately edited.
# For the other question - whether levels/ is still the game as it shipped -
# run `make verify-levels`, which does compare the two and so is expected to
# fail once a level has been changed on purpose.
LEVELCHECK = .levelcheck-stamp

$(LEVELCHECK): tools/mklevels.py $(wildcard calc-data/*.9x*)
	python3 tools/mklevels.py --selftest calc-data
	@touch $@

# The 100% category's manifest: which stages and which overworld Hammer Bros.
# there are to have been through. It is generated from levels/ - the timer
# cannot tell a complete run from one that missed a fortress unless it is told
# what there was to miss - but it is committed rather than built, because the
# timer is bundled from speedrun/ as it stands and a generated module would
# have to exist before make could see it.
#
# So the build checks the committed copy instead of writing it: edit a map and
# this fails, rather than leaving a category quietly asking for a stage that is
# no longer there. `make stages` writes the new one.
STAGES = speedrun/stages.ts
STAGECHECK = .stagecheck-stamp

$(STAGECHECK): tools/mkstages.py $(LEVELS) $(STAGES) $(SRCDIR)/map.h
	python3 tools/mkstages.py --check levels $(STAGES)
	@touch $@

stages:
	python3 tools/mkstages.py levels $(STAGES)

# The world maps as graphs, for the routing page to draw and search: committed
# and checked for the same reason as the stage manifest above, and written the
# same way, by `make maps`. It reads the stage manifest's tool for what counts
# as a monster and a castle, so a change there is a change here.
MAPS = routing/maps.ts
MAPCHECK = .mapcheck-stamp

$(MAPCHECK): tools/mkmaps.py tools/mkstages.py $(LEVELS) $(MAPS) \
             $(SRCDIR)/map.h $(SRCDIR)/level.h
	python3 tools/mkmaps.py --check levels $(MAPS)
	@touch $@

maps:
	python3 tools/mkmaps.py levels $(MAPS)

# Both tools read the asset list out of assets.cpp and check their half of it,
# so a file added or renamed there has to run them again.
.data-stamp: tools/mkdata.py tools/mklevels.py $(LEVELS) \
             $(SRCDIR)/compat/assets.cpp $(LEVELCHECK)
	python3 tools/mkdata.py calc-data data
	python3 tools/mklevels.py levels data
	@touch $@

data: .data-stamp

# assets.cpp #embeds data/, so the converted files have to exist before it can be
# compiled at all. Once they do, -MMD lists each embedded file in assets.d and
# picks up any later change to it; this stamp is only what gets the first build
# off the ground.
$(SRCDIR)/compat/assets.o: .data-stamp

# Which Emscripten compiled the objects, rewritten only when that changes. They
# cannot be linked by a different one: embind's half of the glue is generated
# from what its headers left in each object, and where the two disagree the link
# still succeeds and the game throws on starting. The version is what is
# compared because the installed files carry the package's dates, not the date
# they were installed.
CCSTAMP = .cc-stamp

$(CCSTAMP): FORCE
	@version="$$($(CC) --version)" || exit 1; \
	echo "$$version" | cmp -s - $@ || echo "$$version" > $@

FORCE:

# CFLAGS and LDFLAGS live here, so a change to this file has to rebuild and
# relink - the same reason the data and the headers are prerequisites.
$(OBJS) $(TAS_OBJS): Makefile $(CCSTAMP)

# Order-only: the link also drops mario.wasm next to $@, so the directory has
# to exist, but its timestamp must not force a relink.
$(TARGET): $(OBJS) Makefile | $(BUILDDIR)
	$(CC) $(OBJS) $(LDFLAGS) -o $@

# Byproduct of that link. Naming it with an empty recipe is what tells make it
# is already up to date once $(TARGET) is, rather than having no rule.
$(BUILDDIR)/mario.wasm: $(TARGET) ;

$(TAS_OBJDIR)/compat/assets.o: .data-stamp

$(TAS_TARGET): $(TAS_OBJS) $(SRCDIR)/tas-runtime.js Makefile
	$(CC) $(TAS_OBJS) $(TAS_LDFLAGS) -o $@

$(BUILDDIR)/mario-tas.wasm: $(TAS_TARGET) ;

$(TAS_OBJDIR)/%.o: $(SRCDIR)/%.cpp
	@mkdir -p $(dir $@)
	$(CC) $(TAS_CFLAGS) -c $< -o $@

# mkdist.py empties $(OUTDIR) and refills it, so there is nothing here for make
# to build incrementally and nothing for a stale hash to survive in.
$(DIST): $(TARGET) $(BUILDDIR)/mario.wasm \
         index.html shell.js shell.css ma_texts.json $(SPEEDRUN) $(PRACTICE) \
         $(PLAYBACK) \
         data.html data.css $(ANALYSIS) \
         routing.html routing.css $(ROUTING) routing-search.wasm \
         $(TAS_TARGET) $(BUILDDIR)/mario-tas.wasm tas.html tas.css $(TAS) \
         $(TYPECHECK) tools/mkdist.py Makefile | $(ESBUILD)
	ESBUILD=$(ESBUILD) python3 tools/mkdist.py $(BUILDDIR) $(OUTDIR)
	@touch $@

# Order-only where it is used: reinstalling the minifier must not force a
# rebuild of anything it did not change.
$(ESBUILD): package-lock.json
	npm ci --ignore-scripts
	@touch $@

# Installed by that same npm ci, the way mario.wasm falls out of the link above.
$(TSC): $(ESBUILD) ;

# A type error fails the build rather than riding along into dist/: nothing
# downstream of here would notice one, least of all esbuild.
$(TYPECHECK): $(SPEEDRUN) $(PRACTICE) $(PLAYBACK) $(ANALYSIS) $(ROUTING) $(TAS) tsconfig.json \
              $(STAGECHECK) $(MAPCHECK) | $(TSC)
	$(TSC) --noEmit
	@touch $@

# The speedrun module is the one source here a browser cannot load as it
# stands, and serving this directory as it is - index.html reaches shell.js and
# shell.css by name - is how a change gets tried without building dist/. So it
# is bundled beside its source for that, gitignored and read by nothing else;
# dist/'s own copy is built from the same entry point by mkdist.py.
speedrun.js: $(SPEEDRUN) $(TYPECHECK) | $(ESBUILD)
	$(ESBUILD) speedrun/index.ts --bundle --format=esm --target=esnext \
		--outfile=$@

# The same for the practice panel: shell.js imports it by its built name, so
# serving this directory as it stands needs the types stripped off it first.
practice.js: $(PRACTICE) $(TYPECHECK) | $(ESBUILD)
	$(ESBUILD) $(PRACTICE) --format=esm --target=esnext --outfile=$@

# And for movie playback, which shell.js imports by its built name as well.
playback.js: $(PLAYBACK) $(TAS) $(TYPECHECK) | $(ESBUILD)
	$(ESBUILD) $(PLAYBACK) --bundle --format=esm --target=esnext \
		--outfile=$@

# And for the data page, which data.html reaches by this name.
analysis.js: $(ANALYSIS) $(SPEEDRUN) $(TYPECHECK) | $(ESBUILD)
	$(ESBUILD) analysis/index.ts --bundle --format=esm --target=esnext \
		--outfile=$@

# And the routing page, which routing.html reaches by this name, and its
# worker, which the page reaches as ./routing-worker.js beside itself.
routing.js: $(ROUTING) $(ANALYSIS) $(SPEEDRUN) $(TYPECHECK) | $(ESBUILD)
	$(ESBUILD) routing/index.ts --bundle --format=esm --target=esnext \
		--outfile=$@

routing-worker.js: $(ROUTING) $(SPEEDRUN) $(TYPECHECK) | $(ESBUILD)
	$(ESBUILD) routing/worker.ts --bundle --format=esm --target=esnext \
		--outfile=$@

# And the TAS page, which tas.html reaches by this name. It fetches the TAS
# build of the game from beside itself, as mario-tas.js and mario-tas.wasm, and
# runs it in its worker, which it reaches as ./tas-worker.js beside itself.
tas.js: $(TAS) $(TYPECHECK) | $(ESBUILD)
	$(ESBUILD) tas/index.ts --bundle --format=esm --target=esnext \
		--outfile=$@

tas-worker.js: $(TAS) $(TYPECHECK) | $(ESBUILD)
	$(ESBUILD) tas/worker.ts --bundle --format=esm --target=esnext \
		--outfile=$@

# And the search the worker loads, which it reaches as ./routing-search.wasm
# beside itself. Cargo keeps its own build under the crate, and decides for
# itself what to rebuild; this copy is only where the page looks. The Makefile
# is a prerequisite because SEARCH_FEATURES lives in it: cargo notices a change
# to them, but only once make runs it.
routing-search.wasm: $(SEARCH) Makefile
	CARGO_TARGET_WASM32_UNKNOWN_UNKNOWN_RUSTFLAGS=-Ctarget-feature=$(SEARCH_FEATURES) \
	cargo build --release --locked --lib --target wasm32-unknown-unknown \
		--manifest-path $(SEARCH_CRATE)/Cargo.toml
	cp $(SEARCH_WASM) $@

$(BUILDDIR):
	mkdir -p $@

%.o: %.cpp
	$(CC) $(CFLAGS) -c $< -o $@

format: $(SRCS) $(HDRS)
	clang-format --style=file --sort-includes -i $(SRCS) $(HDRS)

typecheck: $(TYPECHECK)

# Not part of the build: this one does compare levels/ against the shipped
# data, so it answers "is this still the original game" rather than "does the
# tool round-trip". Expected to fail once a level has been edited on purpose.
verify-levels:
	python3 tools/mklevels.py --verify levels calc-data


-include $(DEPS)

clean:
	rm -f $(OBJS) $(DEPS) .data-stamp $(LEVELCHECK) $(STAGECHECK) $(DIST) \
	      $(MAPCHECK) $(TYPECHECK) $(CCSTAMP) speedrun.js practice.js playback.js analysis.js \
	      routing.js routing-worker.js routing-search.wasm tas.js tas-worker.js
	rm -rf $(OUTDIR) $(BUILDDIR) data $(SEARCH_CRATE)/target
