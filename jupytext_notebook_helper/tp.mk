# Reusable make rules for jupytext-percent teaching practicals.
#
# Include from a project Makefile (after setting any project-specific variables):
#
#     ZIP      := ../static/tp/tp-mycourse-uv.zip
#     include $(shell uv run python -m jupytext_notebook_helper.tpmk)
#
# Course-level package lists belong in the course's pyproject.toml rather than
# here (see jupytext_notebook_helper/config.py):
#
#     [tool.jupytext-notebook-helper]
#     pip-force-include = ["sentencepiece"]   # not imported, still needed
#     pip-exclude = ["mycourse-internal"]     # never pip-installed by students
#     student-base-deps = ["cs-lab>=1.0"]
#
# Generates four variants per source plus a uv bundle. Every output directory
# has one sub-directory per variant, `$(LOCAL_SUBDIR)/` and `$(COLAB_SUBDIR)/`
# (before 2.0 the local notebooks sat at its root — see `clean` below):
#   $(SOURCES_DIR)/<name>.py -> $(DESTDIR_TP)/local/<name>.ipynb    student . local
#                            -> $(DESTDIR_TP)/colab/<name>.ipynb    student . Colab (self-installs)
#                            -> $(TEACHER_DIR)/local/<name>.ipynb   teacher . local (solutions)
#                            -> $(TEACHER_DIR)/colab/<name>.ipynb   teacher . Colab
#                            +  $(ZIP) = pyproject + uv.lock + local notebooks + README
#                                       (BUNDLE_NOTEBOOKS=no drops the notebooks,
#                                        BUNDLE_EXTRA adds files at the zip root)
#   The zip only ever carries the *local* notebooks: it ships a pinned uv env, so
#   the self-installing Colab variants would be redundant there.
#
# Optional `make solution` adds a student-facing corrigé (solutions kept, but no
# instructor cells / [[...]] markers / tag comments):
#   $(SOURCES_DIR)/<name>.py -> $(SOLUTION_DIR)/local/<name>.ipynb  solution . local
#                            -> $(SOLUTION_DIR)/colab/<name>.ipynb  solution . Colab
#                            +  $(SOLUTION_ZIP) = the same uv bundle, solution
#                                       notebooks in place of the student ones
#                                       (only when SOLUTION_ZIP is set)
#
# A course may also publish the student tree to a public git repository
# (GIT_PUBLISH_URL, `make publish-git`): a student clones it and pulls the
# updates, and — on GitHub — the Colab notebooks open in Colab from it, which
# no .ipynb served over plain HTTPS can do.
#
# What is handed out, and what of it comes with its corrigé, is written in each
# source's own header (see jupytext_notebook_helper.selection):
#     publish: no     the practical is built for the teacher and run by `check`,
#                     but reaches no student — no notebook under $(DESTDIR_TP),
#                     no entry in the bundle, the index page or the manifest
#     solution: yes   its corrigé is released; `solution: no` holds it back
# PUBLISH_SOLUTIONS (default no) is what a header that says nothing means, so a
# course still releases every corrigé at once by flipping it — and a single one
# early by writing `solution: yes` in that practical alone. A course that keeps
# its schedule elsewhere names the released ones there instead: SOLUTIONS, a
# header that says nothing then means yes for those. `make show-selection`
# prints the result. Whatever is not released stays off the server: `make rsync`
# keeps $(SOLUTION_ZIP) and $(SOLUTION_DIR) away, and `make manifest` does not
# list them. Both only concern files that live under $(DESTDIR_TP) — the
# directory that is deployed — e.g.
#     SOLUTION_DIR := $(DESTDIR_TP)/solution
#     SOLUTION_ZIP := $(DESTDIR_TP)/tp-mycourse-uv-solution.zip
#
# A practical may come with a paper exercise sheet (a TD), written in Typst:
#   $(EXERCISES_DIR)/<name>.typ -> $(DESTDIR_TP)/$(EXERCISES_SUBDIR)/<name>.pdf    student
#                               -> $(TEACHER_DIR)/$(EXERCISES_SUBDIR)/<name>.pdf   with solutions
#                               -> $(SOLUTION_DIR)/$(EXERCISES_SUBDIR)/<name>.pdf  with solutions (make solution)
# The sheet reads `sys.inputs.solution` ("true"/"false") to show or hide its
# answers; anything else in $(EXERCISES_DIR) (a shared template, figures) is a
# dependency of every sheet. Same `publish:`/`solution:` selection as the
# notebook it goes with. See docs/exercises.md.
#
# Cell-tag gating (in the sources): [[student]]..[[/student]] blanks solutions;
# tags `teacher`, `colab`, `not-colab`. The Colab `%pip install` cell is inserted
# automatically (before the first code cell) for the .colab variants; an empty
# `pip`-tagged cell is only needed to place it somewhere else.

# This file's directory, for the scripts that come with it (read before any
# include changes MAKEFILE_LIST).
TP_MK_DIR := $(dir $(lastword $(MAKEFILE_LIST)))

# ---- configurable variables (override before the include) ----
SOURCES_DIR    ?= sources
# The course order of the practicals, as source names separated by blanks:
# what the manifest, the index page and `outline` follow. Empty: the file
# names' order (01-..., 02-...). A course whose sources carry no number reads
# it from wherever it keeps its schedule, e.g. a file shared with its slides.
# Sources it does not name come last; `check-order` (run by `check` when ORDER
# is set) reports them, as an error with ORDER_STRICT=yes.
ORDER          ?=
ORDER_STRICT   ?=
# Practicals in development, as source names separated by blanks: held back
# like a `publish: no` header (no student notebook, sheet nor corrigé), but
# handed out by the development targets — `rsync-dev`, `stage-dev` — which
# build a second student tree, $(DEV_DESTDIR_TP), with them in. A course that
# keeps its schedule elsewhere reads them from there, as it does ORDER. The
# manifest still lists them: the slides that link to them decide for
# themselves what is in development.
DEV            ?=
# Set (to anything) by the development targets for the build they run: DEV is
# then handed out like any other practical. Not meant to be set by hand.
DEV_BUILD      ?=
DESTDIR_TP     ?= ../static/tp
# The student tree of the development build (see DEV), and where `rsync-dev`
# deploys it. Its own directory, so that a development build never leaves a
# practical in development in $(DESTDIR_TP).
DEV_DESTDIR_TP ?= $(DESTDIR_TP)-dev
SSH_PATH_DEV   ?=
TEACHER_DIR    ?= teacher
SOLUTION_DIR   ?= solution
# Sub-directories (of each of the three output directories above) holding the
# local and the Colab variants, e.g. student/local/<name>.ipynb and
# student/colab/<name>.ipynb. Neither may be empty, and they must differ.
LOCAL_SUBDIR   ?= local
COLAB_SUBDIR   ?= colab
ROOT           ?= ..
PYTHON         ?= uv run
# Directory holding the internal library modules that get inlined when a source
# does `from <module> import <names>` (see the filter's --src-root).
SRC_ROOT       ?= src
DEPDIR         ?= .deps
TESTED_DIR     ?= .tested
RESOLVED_DIR   ?= .resolved
BUNDLE_DIR     ?= .tp-bundle
ZIP            ?= $(DESTDIR_TP)/tp-uv.zip
STUDENT_README ?= $(SOURCES_DIR)/STUDENT_README.md
# The student bundle ships a minimal env GENERATED from the union of the
# per-notebook `.pkgs` manifests (written by the filter when building the Colab/pip
# variant) plus a small base — never the repo's pyproject (which carries editable /
# instructor deps that break `uv sync` once unzipped elsewhere).
STUDENT_ENV_DIR       ?= student-env
STUDENT_ENV_NAME      ?= tp-student-env
STUDENT_REQUIRES_PYTHON ?= >=3.11, <3.15
# Added to what the notebooks import. jupyter / jupyterlab / ipywidgets are
# always included; a course's own additions are better placed in its
# pyproject.toml ([tool.jupytext-notebook-helper] student-base-deps), which can
# carry version constraints without shell quoting.
STUDENT_BASE_DEPS     ?=
BUNDLE_PYPROJECT      ?= $(STUDENT_ENV_DIR)/pyproject.toml
BUNDLE_LOCK           ?= $(STUDENT_ENV_DIR)/uv.lock
# Ship the student notebooks inside the bundle (default). Set to `no` for an
# environment-only archive — uv project + README (+ $(BUNDLE_EXTRA)) — that
# students can download once to pre-build the env / pre-download models while
# the notebooks are still being written and distributed separately.
BUNDLE_NOTEBOOKS      ?= yes
# Extra files copied at the ROOT of the bundle, e.g. a standalone pre-download
# script: BUNDLE_EXTRA := src/mylib/resources.py
BUNDLE_EXTRA          ?=
# Second bundle, with the solution notebooks ($(SOLUTION_DIR), local variants).
# Empty: not built.
SOLUTION_ZIP          ?=
# Whether a corrigé is released (deployed by `rsync`, listed by `manifest`)
# when its source's header does not say. A header always wins, so a practical
# can be released alone (`solution: yes`) or held back (`solution: no`).
PUBLISH_SOLUTIONS     ?= no
# The practicals whose corrigé is released, as source names separated by
# blanks: what their header means when it says nothing (a header still wins).
# For a course that keeps its schedule outside the sources, as ORDER and DEV.
SOLUTIONS             ?=
# The index page handed to the students, at the root of $(DESTDIR_TP) — see the
# `index` target below. INDEX_TITLE is the switch: empty means no page.
INDEX_TITLE           ?=
# Where it is written. It must stay inside $(DESTDIR_TP): the links are relative
# to it, and it is deployed with the notebooks.
INDEX_HTML            ?= $(DESTDIR_TP)/index.html
# An HTML fragment inserted under the title (what the course is, which Python,
# where to ask for help). Inserted verbatim — it is the course's own file.
INDEX_INTRO           ?=
# A line at the bottom of the page, and the page's language tag.
INDEX_FOOTER          ?=
INDEX_LANG            ?= en
# Headings to list the practicals under (the course's lectures), as the JSON
# OUTLINE_GROUPS is; empty: one table. Optional practicals are marked.
INDEX_GROUPS          ?=
# How the archives are named on the page. Empty keeps the index's own wording
# ("Notebooks and environment" / "Solutions").
INDEX_STUDENT_LABEL   ?=
INDEX_SOLUTION_LABEL  ?=
# The manifest the page is built from: a build artifact, not for the server.
INDEX_MANIFEST        ?= $(BUNDLE_DIR)/index-manifest.json
# Paper exercise sheets (TD), one Typst file per practical: see docs/exercises.md.
EXERCISES_DIR         ?= exercises
EXERCISES_SUBDIR      ?= exercises
TYPST                 ?= typst
TYPST_ARGS            ?=
MANIFEST_EXERCISES_LABEL          ?= Exercises (PDF)
MANIFEST_EXERCISES_SOLUTION_LABEL ?= Exercises — solution (PDF)
# Passed to the filter for the Colab install cell; --uv-root tells it where
# uv.lock/pyproject.toml live (relative to the build dir). Append
# --pip-exclude / --pip-force-include to change *what* is installed, and
# --pip-relax to keep a package on the line but without its `==x.y.*` pin
# (for what the hosted runtime preinstalls and pins itself, e.g. numpy/torch
# on Colab). The same lists can live in the course pyproject.toml, under
# [tool.jupytext-notebook-helper].
PIP_ARGS       ?= --uv-root $(ROOT)

# `yes` unless BUNDLE_NOTEBOOKS says otherwise (no/false/0/off, any case).
ifeq ($(filter $(BUNDLE_NOTEBOOKS),no No NO false False FALSE 0 off Off OFF),)
BUNDLE_WITH_NOTEBOOKS := yes
else
BUNDLE_WITH_NOTEBOOKS :=
endif

# `yes` only if PUBLISH_SOLUTIONS says so — the safe default is to keep them
# back. This is the course-wide *default*: what a source whose header says
# nothing about its corrigé means (see $(SELECT) below, and `show-selection`).
ifneq ($(filter $(PUBLISH_SOLUTIONS),yes Yes YES true True TRUE 1 on On ON),)
SOLUTIONS_PUBLISHED := yes
else
SOLUTIONS_PUBLISHED :=
endif

# $(call under_destdir,<path>): <path> relative to $(DESTDIR_TP), or empty when
# it lies elsewhere (and so is not deployed with the notebooks, nor served from
# the manifest's base URL). Paths are compared as written: no `./` prefix.
under_destdir = $(patsubst $(DESTDIR_TP)/%,%,$(filter $(DESTDIR_TP)/%,$(1)))

RUN    := $(PYTHON) python -m jupytext_notebook_helper.run --src-root $(SRC_ROOT)

ifeq ($(strip $(COLAB_SUBDIR)),)
$(error COLAB_SUBDIR must not be empty: the Colab notebooks need their own sub-directory)
endif
ifeq ($(strip $(LOCAL_SUBDIR)),)
$(error LOCAL_SUBDIR must not be empty: the local notebooks need their own sub-directory)
endif
ifeq ($(strip $(LOCAL_SUBDIR)),$(strip $(COLAB_SUBDIR)))
$(error LOCAL_SUBDIR and COLAB_SUBDIR must differ)
endif

STUDENT_LOCAL_DIR  := $(DESTDIR_TP)/$(LOCAL_SUBDIR)
TEACHER_LOCAL_DIR  := $(TEACHER_DIR)/$(LOCAL_SUBDIR)
SOLUTION_LOCAL_DIR := $(SOLUTION_DIR)/$(LOCAL_SUBDIR)
STUDENT_COLAB_DIR  := $(DESTDIR_TP)/$(COLAB_SUBDIR)
TEACHER_COLAB_DIR  := $(TEACHER_DIR)/$(COLAB_SUBDIR)
SOLUTION_COLAB_DIR := $(SOLUTION_DIR)/$(COLAB_SUBDIR)

# The filter writes $(DEPDIR)/<name>.d, making every variant depend on the
# `src/` modules it inlines; it is told which paths those variants have.
FILTER := $(PYTHON) python -m jupytext_notebook_helper.filter --src-root $(SRC_ROOT) \
	$(foreach d,$(STUDENT_LOCAL_DIR) $(STUDENT_COLAB_DIR) $(TEACHER_LOCAL_DIR) \
		$(TEACHER_COLAB_DIR) $(SOLUTION_LOCAL_DIR) $(SOLUTION_COLAB_DIR),--dep-target "$(d)")

PY_NOTEBOOKS  := $(wildcard $(SOURCES_DIR)/*.py)
NAMES         := $(patsubst $(SOURCES_DIR)/%.py,%,$(PY_NOTEBOOKS))

# What each source's own header says: `publish: no` keeps a practical out of
# everything students see, `solution: yes|no` decides its corrigé one by one
# (see jupytext_notebook_helper.selection). Both lists come back from a single
# process at parse time — `P:<name>` for published, `S:<name>` for a released
# corrigé — rather than from a generated makefile there would then be a rule
# to keep fresh.
#
# $(NAMES) stays the whole of $(SOURCES_DIR): the teacher notebooks and
# `check` cover every source, published or not. A practical held back must not
# be a practical left to rot.
ORDER_ARGS = $(if $(strip $(ORDER)),--order "$(strip $(ORDER))")
SOLUTIONS_ARGS = $(if $(strip $(SOLUTIONS)),--solutions "$(strip $(SOLUTIONS))")
SELECT := $(PYTHON) python -m jupytext_notebook_helper.selection \
	--sources $(SOURCES_DIR) $(ORDER_ARGS) $(SOLUTIONS_ARGS) \
	--solutions-default $(if $(SOLUTIONS_PUBLISHED),yes,no)
SELECTION       := $(shell $(SELECT) --format tags)
PUBLISHED_NAMES := $(patsubst P:%,%,$(filter P:%,$(SELECTION)))
SOLUTION_NAMES  := $(patsubst S:%,%,$(filter S:%,$(SELECTION)))
# DEV, held back unless this is the development build.
ifeq ($(strip $(DEV_BUILD)),)
PUBLISHED_NAMES := $(filter-out $(DEV),$(PUBLISHED_NAMES))

SOLUTION_NAMES  := $(filter-out $(DEV),$(SOLUTION_NAMES))
endif

#: Deletes from the student tree the notebooks no longer handed out (marked
#: dev or `publish: no` since they were built): `rsync` and `stage` send the
#: whole tree, which would otherwise publish them again.
define prune_unpublished
@for dir in $(DESTDIR_TP)/$(LOCAL_SUBDIR) $(DESTDIR_TP)/$(COLAB_SUBDIR); do \
	[ -d "$$dir" ] || continue; \
	for nb in "$$dir"/*.ipynb; do \
		[ -e "$$nb" ] || continue; \
		name=$$(basename "$$nb" .ipynb); \
		case " $(PUBLISHED_NAMES) " in *" $$name "*) ;; \
		*) echo "not handed out any more: $$nb"; rm -f "$$nb" ;; esac; \
	done; \
done
endef
HELD_BACK_NAMES := $(filter-out $(PUBLISHED_NAMES),$(NAMES))
# `yes` when at least one corrigé is released: what used to be
# PUBLISH_SOLUTIONS alone now also depends on what the headers say.
SOLUTIONS_RELEASED := $(if $(strip $(SOLUTION_NAMES)),yes,)

STUDENT_LOCAL := $(PUBLISHED_NAMES:%=$(STUDENT_LOCAL_DIR)/%.ipynb)
STUDENT_COLAB := $(PUBLISHED_NAMES:%=$(STUDENT_COLAB_DIR)/%.ipynb)
TEACHER_LOCAL := $(NAMES:%=$(TEACHER_LOCAL_DIR)/%.ipynb)
TEACHER_COLAB := $(NAMES:%=$(TEACHER_COLAB_DIR)/%.ipynb)
SOLUTION_LOCAL := $(SOLUTION_NAMES:%=$(SOLUTION_LOCAL_DIR)/%.ipynb)
SOLUTION_COLAB := $(SOLUTION_NAMES:%=$(SOLUTION_COLAB_DIR)/%.ipynb)
# Exercise sheets: those of a known practical, following its selection. Every
# other file under $(EXERCISES_DIR) (template, figures) is a shared dependency.
EXERCISE_SOURCES   := $(wildcard $(EXERCISES_DIR)/*.typ)
EXERCISE_ALL_NAMES := $(patsubst $(EXERCISES_DIR)/%.typ,%,$(EXERCISE_SOURCES))
EXERCISE_NAMES     := $(filter $(NAMES),$(EXERCISE_ALL_NAMES))
EXERCISE_ORPHANS   := $(filter-out $(NAMES),$(EXERCISE_ALL_NAMES))
EXERCISE_DEPS      := $(if $(EXERCISE_SOURCES),$(filter-out $(EXERCISE_SOURCES),\
                        $(shell find $(EXERCISES_DIR) -type f 2>/dev/null)))
EXERCISE_PUBLISHED := $(filter $(PUBLISHED_NAMES),$(EXERCISE_NAMES))
EXERCISE_SOLUTIONS := $(filter $(SOLUTION_NAMES),$(EXERCISE_NAMES))
STUDENT_EXERCISES  := $(EXERCISE_PUBLISHED:%=$(DESTDIR_TP)/$(EXERCISES_SUBDIR)/%.pdf)
TEACHER_EXERCISES  := $(EXERCISE_NAMES:%=$(TEACHER_DIR)/$(EXERCISES_SUBDIR)/%.pdf)
SOLUTION_EXERCISES := $(EXERCISE_SOLUTIONS:%=$(SOLUTION_DIR)/$(EXERCISES_SUBDIR)/%.pdf)
# Older output names, removed by `clean` so an upgraded checkout does not keep
# serving stale notebooks: <name>.colab.ipynb (before 0.8) and <name>.ipynb at
# the root of an output directory (before 2.0).
LEGACY_OUTPUTS := $(foreach d,$(DESTDIR_TP) $(TEACHER_DIR) $(SOLUTION_DIR), \
                    $(NAMES:%=$(d)/%.colab.ipynb) $(NAMES:%=$(d)/%.ipynb))
DEPFILES      := $(NAMES:%=$(DEPDIR)/%.d)
TESTED        := $(NAMES:%=$(TESTED_DIR)/%.tested)
RESOLVED      := $(NAMES:%=$(RESOLVED_DIR)/%.resolved)

.PHONY: all student notebooks teacher solution bundle check check-raw \
	check-bundle show-tests show-raw show-selection lab lab-test clean

# `help` used to be the first target here, and so the default goal; it now sits
# at the bottom, one section per kind of work, so say it explicitly — unless the
# project declared a target of its own before the include.
ifeq ($(.DEFAULT_GOAL),)
.DEFAULT_GOAL := help
endif

# The corrigé bundle only exists once a corrigé is released; asking for it
# otherwise would archive the env under a name that promises solutions.
SOLUTION_ZIP_BUILT := $(if $(SOLUTIONS_RELEASED),$(SOLUTION_ZIP))

# $(call prune_stale,<directory>,<names kept>[,<extension>]): remove the files
# (notebooks by default, `pdf` for the exercise sheets) of
# practicals that directory is no longer meant to hold. A `publish: no` added
# to a header is otherwise invisible — the file built last week stays on disk,
# and rsync keeps serving it.
define prune_stale
	@for f in $(1)/*.$(or $(3),ipynb); do \
		[ -e "$$f" ] || continue; \
		stem=$$(basename "$$f" .$(or $(3),ipynb)); \
		case " $(2) " in \
			*" $$stem "*) ;; \
			*) echo "  $$f: no longer handed out, removing"; rm -f "$$f";; \
		esac; \
	done
endef

all: student teacher
# No bundle while every practical is held back (`publish: no`): the student
# env is derived from the published notebooks, and there are none yet.
student: $(STUDENT_LOCAL) $(STUDENT_COLAB) $(if $(PUBLISHED_NAMES),$(ZIP))
	$(call prune_stale,$(STUDENT_LOCAL_DIR),$(PUBLISHED_NAMES))
	$(call prune_stale,$(STUDENT_COLAB_DIR),$(PUBLISHED_NAMES))
	$(if $(EXERCISE_SOURCES),$(call prune_stale,$(DESTDIR_TP)/$(EXERCISES_SUBDIR),$(EXERCISE_PUBLISHED),pdf))
notebooks: student  # backward-compatible alias
teacher: $(TEACHER_LOCAL) $(TEACHER_COLAB)
solution: $(SOLUTION_LOCAL) $(SOLUTION_COLAB) $(SOLUTION_ZIP_BUILT)
	$(call prune_stale,$(SOLUTION_LOCAL_DIR),$(SOLUTION_NAMES))
	$(call prune_stale,$(SOLUTION_COLAB_DIR),$(SOLUTION_NAMES))
bundle: $(ZIP) $(SOLUTION_ZIP_BUILT)

# ---- exercise sheets (Typst) ------------------------------------------------
# $(call typst_sheet,<true|false>): compile $< to $@, answers shown or not.
# --root is the exercises directory, so a sheet may import any file below it;
# sheets use a relative path ("./lib/td.typ") so editor previews resolve it too.
define typst_sheet
	@mkdir -p $(@D)
	$(TYPST) compile --root $(EXERCISES_DIR) --input solution=$(1) $(TYPST_ARGS) $< $@
endef

$(DESTDIR_TP)/$(EXERCISES_SUBDIR)/%.pdf: $(EXERCISES_DIR)/%.typ $(EXERCISE_DEPS)
	$(call typst_sheet,false)
$(TEACHER_DIR)/$(EXERCISES_SUBDIR)/%.pdf: $(EXERCISES_DIR)/%.typ $(EXERCISE_DEPS)
	$(call typst_sheet,true)
$(SOLUTION_DIR)/$(EXERCISES_SUBDIR)/%.pdf: $(EXERCISES_DIR)/%.typ $(EXERCISE_DEPS)
	$(call typst_sheet,true)

.PHONY: exercises check-exercises
exercises: $(STUDENT_EXERCISES) $(TEACHER_EXERCISES)
student: $(STUDENT_EXERCISES)
teacher: $(TEACHER_EXERCISES)
solution: $(SOLUTION_EXERCISES)

# Both variants of every sheet compile; a sheet with no practical of the same
# name is reported (it would be built for no one).
check-exercises: $(TEACHER_EXERCISES) $(STUDENT_EXERCISES)
	@$(if $(EXERCISE_ORPHANS),echo "WARNING: exercise sheets with no practical: $(EXERCISE_ORPHANS)" >&2,true)
	@echo "Exercise sheets: $(words $(EXERCISE_NAMES)) compiled"

# Each variant has its own directory, so the patterns below never compete.
# Every recipe creates its own directory with `mkdir -p $(@D)`.

# student . Colab — auto `%pip install` cell, no solutions, drop not-colab.
$(STUDENT_COLAB_DIR)/%.ipynb: $(SOURCES_DIR)/%.py | $(DEPDIR)
	@mkdir -p $(@D)
	$(FILTER) --depdir $(DEPDIR) --colab --exclude teacher,not-colab $(PIP_ARGS) $< > $@ || rm -f "$@"

# student . local — no install cell, no solutions.
$(STUDENT_LOCAL_DIR)/%.ipynb: $(SOURCES_DIR)/%.py | $(DEPDIR)
	@mkdir -p $(@D)
	$(FILTER) --depdir $(DEPDIR) --exclude teacher,colab,pip $< > $@ || rm -f "$@"

# teacher . Colab — solutions + auto `%pip install` cell (no not-colab helper).
$(TEACHER_COLAB_DIR)/%.ipynb: $(SOURCES_DIR)/%.py | $(DEPDIR)
	@mkdir -p $(@D)
	$(FILTER) --depdir $(DEPDIR) --colab --teacher --exclude not-colab $(PIP_ARGS) $< > $@ || rm -f "$@"

# teacher . local — solutions, instructor helper cell kept.
$(TEACHER_LOCAL_DIR)/%.ipynb: $(SOURCES_DIR)/%.py | $(DEPDIR)
	@mkdir -p $(@D)
	$(FILTER) --depdir $(DEPDIR) --teacher --exclude colab,pip $< > $@ || rm -f "$@"

# solution (corrigé) . Colab — solutions kept, auto `%pip install` cell, but no
# instructor content: teacher-tagged cells dropped, no tag comments, no markers.
$(SOLUTION_COLAB_DIR)/%.ipynb: $(SOURCES_DIR)/%.py | $(DEPDIR)
	@mkdir -p $(@D)
	$(FILTER) --depdir $(DEPDIR) --colab --solution --exclude teacher,not-colab $(PIP_ARGS) $< > $@ || rm -f "$@"

# solution (corrigé) . local — solutions kept, no install cell, no instructor content.
$(SOLUTION_LOCAL_DIR)/%.ipynb: $(SOURCES_DIR)/%.py | $(DEPDIR)
	@mkdir -p $(@D)
	$(FILTER) --depdir $(DEPDIR) --solution --exclude teacher,colab,pip $< > $@ || rm -f "$@"

# Generated student env: union of the per-notebook package manifests (written by
# the filter into $(DEPDIR)/<name>.pkgs while building the Colab variant) + a small
# base to run notebooks. Depends on the Colab notebooks so the manifests exist.
$(STUDENT_ENV_DIR)/pyproject.toml: $(STUDENT_COLAB) $(ROOT)/pyproject.toml
	@$(PYTHON) python -m jupytext_notebook_helper.studentenv \
	  --depdir $(DEPDIR) --uv-root $(ROOT) --output $@ \
	  --name '$(STUDENT_ENV_NAME)' \
	  --requires-python '$(STUDENT_REQUIRES_PYTHON)' \
	  $(foreach dep,$(STUDENT_BASE_DEPS),--base-dep '$(dep)')

$(STUDENT_ENV_DIR)/uv.lock: $(STUDENT_ENV_DIR)/pyproject.toml
	cd $(STUDENT_ENV_DIR) && uv lock

# Self-contained uv bundle: pyproject + uv.lock + README (+ $(BUNDLE_EXTRA)),
# and the local notebooks given — never the self-installing Colab variants,
# which a pinned uv env makes redundant. Each archive is staged in its own
# directory, so that `make -j` can build both at once.
#   $(call build_bundle,<zip>,<notebooks, empty for none>)
define build_bundle
	@rm -rf $(BUNDLE_DIR)/$(notdir $(1))
	@mkdir -p $(BUNDLE_DIR)/$(notdir $(1)) $(dir $(1))
	cp $(BUNDLE_PYPROJECT) $(BUNDLE_DIR)/$(notdir $(1))/pyproject.toml
	cp $(BUNDLE_LOCK) $(BUNDLE_DIR)/$(notdir $(1))/uv.lock
	cp $(STUDENT_README) $(BUNDLE_DIR)/$(notdir $(1))/README.md
	$(if $(2),@mkdir -p $(BUNDLE_DIR)/$(notdir $(1))/notebooks)
	$(if $(2),cp $(2) $(BUNDLE_DIR)/$(notdir $(1))/notebooks/)
	$(if $(BUNDLE_EXTRA),cp $(BUNDLE_EXTRA) $(BUNDLE_DIR)/$(notdir $(1))/)
	rm -f $(1)
	# `ZIP=` first: make exports a variable set on ITS command line, and zip
	# reads $ZIP as its own default options — `make ZIP=out/tp.zip` would then
	# hand zip a second output file and fail there rather than here.
	cd $(BUNDLE_DIR)/$(notdir $(1)) && ZIP= zip -r -q $(abspath $(1)) . && cd -
	@rm -rf $(BUNDLE_DIR)/$(notdir $(1))
	@echo "Built $(1)$(if $(2),, (no notebooks))"
endef

BUNDLE_DEPS := $(BUNDLE_PYPROJECT) $(BUNDLE_LOCK) $(STUDENT_README) $(BUNDLE_EXTRA)

# The student bundle. The notebooks are only a prerequisite when they are
# actually shipped (BUNDLE_NOTEBOOKS): otherwise the archive is env-only and
# must stay stable while the notebooks are edited.
BUNDLE_NOTEBOOK_DEPS := $(if $(BUNDLE_WITH_NOTEBOOKS),$(STUDENT_LOCAL))

$(ZIP): $(BUNDLE_NOTEBOOK_DEPS) $(BUNDLE_DEPS)
	$(call build_bundle,$@,$(BUNDLE_NOTEBOOK_DEPS))

# ---- release.json: the bundle, as a release a student can update to -------
# A student who unzipped the bundle and worked in it cannot unzip the next one
# on top. release.json, next to the zip, lists each of its files with a hash,
# for the updater (`cs-lab course update`) to tell what changed since the
# version the student has. Its `id` depends on the content only: rebuilding an
# unchanged bundle keeps it. Only written when the bundle carries the
# notebooks, and lies under $(DESTDIR_TP), so is deployed with them.
RELEASE_JSON ?= $(if $(BUNDLE_WITH_NOTEBOOKS),$(if $(call under_destdir,$(ZIP)),$(DESTDIR_TP)/release.json))
#: The course's release name, which the updater checks before applying one.
RELEASE_NAME ?= $(STUDENT_ENV_NAME)
#: Informative: the source commit a release was built from. Recursive (`=`):
#: git then only runs when release.json is written.
RELEASE_SOURCE_REV = $(shell git describe --always --dirty 2>/dev/null)

ifneq ($(strip $(RELEASE_JSON)),)
# Also on release.py: a new version of it may describe the same zip anew.
$(RELEASE_JSON): $(ZIP) $(TP_MK_DIR)release.py
	@$(PYTHON) python -m jupytext_notebook_helper.release $< --output $@ \
		--name "$(RELEASE_NAME)" --bundle-url "$(call under_destdir,$(ZIP))" \
		$(if $(RELEASE_SOURCE_REV),--source "$(RELEASE_SOURCE_REV)") \
		$(if $(strip $(RELEASE_SHARED_ENV)),--shared-env "$(strip $(RELEASE_SHARED_ENV))") \
		$(if $(strip $(RELEASE_SHARED_CACHE)),--shared-cache "$(strip $(RELEASE_SHARED_CACHE))") \
		$(if $(strip $(SHARED_ENV_ROOM)),--room-name "$(strip $(SHARED_ENV_ROOM))") \
		$(foreach room,$(RELEASE_ROOMS),--room "$(room)")

student: $(if $(PUBLISHED_NAMES),$(RELEASE_JSON))
bundle: $(RELEASE_JSON)
endif

# The solution bundle: the same env, with the corrigé. BUNDLE_NOTEBOOKS does not
# apply — an env-only archive is the student one.
ifneq ($(strip $(SOLUTION_ZIP)),)
$(SOLUTION_ZIP): $(SOLUTION_LOCAL) $(BUNDLE_DEPS)
	$(call build_bundle,$@,$(SOLUTION_LOCAL))
endif

# Resolution test for the bundle: unzip and verify `uv` can resolve the env from
# the shipped pyproject + uv.lock — WITHOUT installing anything (`uv lock --check`).
# Catches e.g. stray editable/path deps that only exist on the instructor's machine.
check-bundle: $(ZIP) $(SOLUTION_ZIP_BUILT)
	@for zip in $^; do \
		tmp=$$(mktemp -d); \
		unzip -q $$zip -d $$tmp; \
		echo "Checking uv resolution of $$zip ..."; \
		if (cd $$tmp && uv lock --check) >/dev/null 2>$$tmp/err; then \
			echo "  PASS: bundle resolves (uv.lock consistent with pyproject)"; rm -rf $$tmp; \
		else \
			echo "  FAIL: bundle does not resolve:"; sed 's/^/    /' $$tmp/err; rm -rf $$tmp; exit 1; \
		fi; \
	done

# ---- check: run each source with internal imports RESOLVED (the default) ----
# Executes exactly the inlined subset a student notebook will contain, so a
# tree-shaking bug (a symbol a copied helper needs, or a module-level side
# effect that was not inlined) surfaces here as a NameError / runtime error —
# at the real source location. This is what students actually get, so it is the
# default `check`. Use `check-raw` for the looser, faster script run.
# ---- running the sources -------------------------------------------------
# How much work an automated run does, and where its output goes. `fast-test`
# is never auto-selected, so a check has to ask for it by name.
CHECK_PROFILE      ?= fast-test
CHECK_OUTPUT       ?= off
# Seconds before a runaway source is killed; empty means no limit. perl rather
# than timeout(1), which BSD/macOS does not ship.
CHECK_TIMEOUT      ?=
# Anything else to put in the environment, without editing a recipe:
#   make check NOTEBOOK_ENV="HF_HUB_OFFLINE=1 TOKENIZERS_PARALLELISM=false"
NOTEBOOK_ENV       ?=

CHECK_ENV = NOTEBOOK_PROFILE=$(CHECK_PROFILE) NOTEBOOK_OUTPUT=$(CHECK_OUTPUT) \
            $(NOTEBOOK_ENV)
CHECK_LIMIT = $(if $(CHECK_TIMEOUT),perl -e 'alarm shift @ARGV; exec @ARGV or die' $(CHECK_TIMEOUT),)

# `make check:<name>` runs a single source.
check\:%:
	@$(MAKE) $(RESOLVED_DIR)/$*.resolved

$(RESOLVED_DIR)/%.resolved: $(SOURCES_DIR)/%.py | $(RESOLVED_DIR)
	@rm -f $(RESOLVED_DIR)/$*.failed $@
	@echo "== $* =="
	@$(CHECK_ENV) $(CHECK_LIMIT) $(RUN) $< \
		&& (touch $@ && printf '\033[32m  PASS %s\033[0m\n' "$*") \
		|| (touch $(RESOLVED_DIR)/$*.failed && printf '\033[31m  FAIL %s\033[0m\n' "$*")

check: $(RESOLVED) $(if $(EXERCISE_SOURCES),check-exercises)
	@echo "Done — see 'make show-tests'"

show-tests:
	@printf "  %-28s %s\n" "source" "status"
	@printf "  %-28s %s\n" "------" "------"
	@for n in $(NAMES); do \
		if [ -f "$(RESOLVED_DIR)/$$n.resolved" ]; then s="[PASS]"; \
		elif [ -f "$(RESOLVED_DIR)/$$n.failed" ]; then s="[FAIL]"; \
		else s="[ -- ]"; fi; \
		printf "  %-28s %s\n" "$$n" "$$s"; \
	done

# What of $(SOURCES_DIR) reaches the students, and what stays back — the
# headers' `publish:` / `solution:` keys, read the way the build reads them.
show-selection:
	@printf "  %-40s %s\n" "source" "state"
	@printf "  %-40s %s\n" "------" "-----"
	@$(SELECT) --format report
	@echo
	@echo "  publish: no  in a source's header keeps it out (it is still built"
	@echo "  for the teacher and still run by 'make check'); solution: yes|no"
	@echo "  overrides SOLUTIONS (now: $(or $(strip $(SOLUTIONS)),none)) and"
	@echo "  PUBLISH_SOLUTIONS (now: $(PUBLISH_SOLUTIONS)) for that one."

# ---- check-raw: run each source as a plain script (imports the full src/ ----
# module). Faster and looser than `check`; handy for early debugging, but it
# CANNOT catch inlining / tree-shaking bugs (the whole module is importable).
# `make check-raw:<name>` runs a single source.
check-raw\:%:
	@$(MAKE) $(TESTED_DIR)/$*.tested

$(TESTED_DIR)/%.tested: $(SOURCES_DIR)/%.py | $(TESTED_DIR)
	@rm -f $(TESTED_DIR)/$*.failed $@
	@echo "== $* (raw) =="
	@$(CHECK_ENV) $(CHECK_LIMIT) $(PYTHON) python $< \
		&& (touch $@ && printf '\033[32m  PASS %s\033[0m\n' "$*") \
		|| (touch $(TESTED_DIR)/$*.failed && printf '\033[31m  FAIL %s\033[0m\n' "$*")

check-raw: $(TESTED)
	@echo "Done — see 'make show-raw'"

show-raw:
	@printf "  %-28s %s\n" "source" "status"
	@printf "  %-28s %s\n" "------" "------"
	@for n in $(NAMES); do \
		if [ -f "$(TESTED_DIR)/$$n.tested" ]; then s="[PASS]"; \
		elif [ -f "$(TESTED_DIR)/$$n.failed" ]; then s="[FAIL]"; \
		else s="[ -- ]"; fi; \
		printf "  %-28s %s\n" "$$n" "$$s"; \
	done

# ---- lab: JupyterLab on the built teacher notebooks ----
# $(LAB_DIR) defaults to $(TEACHER_LOCAL_DIR): only the teacher variant keeps the
# `from jupytext_notebook_helper import *` cell and the [[remove]] blocks.
#
# `lab-test` exports NOTEBOOK_PROFILE for the whole server, and the ladder reads
# it at import, so the rung is fixed per *kernel* — restart the kernel to change
# your mind, the server to change the value. Or leave it unset (`make lab`) and
# use the in-notebook chooser. A middle rung rather than `check`'s smallest:
# reduced work, but output still worth looking at.
#
# Note that editing a notebook in Lab does NOT write back to $(SOURCES_DIR):
# $(LAB_DIR) holds build outputs, overwritten as soon as the source is newer.
LAB_DIR       ?= $(TEACHER_LOCAL_DIR)
LAB           ?= $(PYTHON) jupyter lab
LAB_PROFILE   ?= small

lab: $(TEACHER_LOCAL)
	$(LAB) $(LAB_DIR)

lab-test: $(TEACHER_LOCAL)
	NOTEBOOK_PROFILE=$(LAB_PROFILE) $(NOTEBOOK_ENV) $(LAB) $(LAB_DIR)

# $(LEGACY_OUTPUTS): notebooks at their pre-2.0 (or pre-0.8) paths.
# $(TEACHER_DIR) and $(SOLUTION_DIR) go away wholesale, but $(DESTDIR_TP) is
# only cleaned file by file (it is often a shared static/ directory), so the
# old student notebooks would otherwise survive the upgrade and keep being
# deployed. $(GIT_PUBLISH_DIR) is deliberately absent: it is a git clone, and
# may hold a commit that has not been pushed yet.
clean:
	@rm -rf $(TEACHER_DIR) $(SOLUTION_DIR) $(DEPDIR) $(TESTED_DIR) $(RESOLVED_DIR) \
		$(BUNDLE_DIR) $(STUDENT_ENV_DIR) $(STUDENT_LOCAL) $(STUDENT_COLAB) \
		$(STUDENT_LOCAL_DIR) $(STUDENT_COLAB_DIR) $(LEGACY_OUTPUTS) $(ZIP) $(SOLUTION_ZIP) \
		$(INDEX_HTML) $(RELEASE_JSON) $(DESTDIR_TP)/$(EXERCISES_SUBDIR) \
		$(DEV_DESTDIR_TP) $(DEPDIR)-dev $(STUDENT_ENV_DIR)-dev $(BUNDLE_DIR)-dev

# ---- run-teacher: execute the teacher notebooks, and KEEP the result -------
#
# `check` runs the *sources* as scripts, to say pass or fail. This runs the
# built teacher notebooks through Jupyter, at whatever profile the environment
# asks for, and keeps the executed notebooks with their figures — made for a
# night on the best GPU around.
#
#   make run-teacher                        every notebook, profile auto-detected
#   make run-teacher:03-efficiency          just one
#   make run-teacher NOTEBOOK_PROFILE=small a smaller rung
#   make run-teacher RUN_TIMEOUT=1200       give up on a notebook after 20 min
#   make show-run                           the summary, once it is over
#   make check-teacher                      the same runner as a smoke test
#
# What is NOT run again. Each notebook has a stamp under $(RUN_DIR)/.done/,
# keyed by profile; the stamp depends on $(TEACHER_LOCAL_DIR)/<name>.ipynb, which
# itself depends on the source. So a notebook is re-run when its source
# changed, when the profile changed, or when the last run failed (a failure
# leaves no stamp) — and skipped otherwise. `make run-again` forgets every
# stamp. The executed notebook is kept either way: a failure is worth reading.
RUN_DIR     ?= run
#: Where figures go. These notebooks are meant to be read, not just to pass.
RUN_OUTPUT  ?= notebook
#: Wall-clock cap per notebook, in seconds. Empty means none.
RUN_TIMEOUT ?=
#: The rung a smoke test (`check-teacher`) drops to.
RUN_CHECK_PROFILE ?= fast-test

#: The rung actually in force, for the stamp path and the log line. Empty
#: NOTEBOOK_PROFILE is the interesting case: the ladder decides.
RUN_PROFILE_LABEL := $(if $(NOTEBOOK_PROFILE),$(NOTEBOOK_PROFILE),auto)
RUN_STAMP_DIR     := $(RUN_DIR)/.done
RUN_STAMPS        := $(NAMES:%=$(RUN_STAMP_DIR)/%.$(RUN_PROFILE_LABEL))

# NOTEBOOK_PROFILE is exported rather than set on the recipe line, so that
# `NOTEBOOK_PROFILE=small make run-teacher` and `make run-teacher
# NOTEBOOK_PROFILE=small` behave the same. Unset, it stays unset.
ifneq ($(NOTEBOOK_PROFILE),)
export NOTEBOOK_PROFILE
endif
RUN_ENV   = NOTEBOOK_OUTPUT=$(RUN_OUTPUT) $(NOTEBOOK_ENV)
RUN_LIMIT = $(if $(RUN_TIMEOUT),perl -e 'alarm shift @ARGV; exec @ARGV or die' $(RUN_TIMEOUT),)

.PHONY: run-teacher show-run run-again check-teacher
run-teacher\:%:
	@$(MAKE) $(RUN_STAMP_DIR)/$*.$(RUN_PROFILE_LABEL)

# A copy executed in place, rather than nbconvert into another directory: the
# kernel then starts in $(CURDIR), where $(SRC_ROOT)/ and the outputs are.
#
# --allow-errors so one broken cell does not throw away a night's work; the
# error is found afterwards in the saved notebook, and in the missing stamp.
# --timeout=-1 for the same reason: a legitimately slow cell is not a hung one,
# and RUN_TIMEOUT is what bounds a notebook as a whole.
$(RUN_STAMP_DIR)/%.$(RUN_PROFILE_LABEL): $(TEACHER_LOCAL_DIR)/%.ipynb
	@mkdir -p $(RUN_STAMP_DIR)
	@rm -f $(RUN_DIR)/$*.time
	@cp $< $(RUN_DIR)/$*.ipynb
	@echo "== $* (profile $(RUN_PROFILE_LABEL)) =="
	@start=$$(date +%s); \
	if $(RUN_ENV) $(RUN_LIMIT) $(PYTHON) jupyter execute --inplace \
			--allow-errors --timeout=-1 $(RUN_DIR)/$*.ipynb \
			> $(RUN_DIR)/$*.log 2>&1 \
		&& ! grep -q '"output_type": "error"' $(RUN_DIR)/$*.ipynb; then \
		ok=1; \
	else \
		ok=0; \
	fi; \
	elapsed=$$(( $$(date +%s) - start )); \
	echo "$$elapsed" > $(RUN_DIR)/$*.time; \
	if [ $$ok = 1 ]; then \
		touch $@; \
		printf "\033[32m  OK   %-28s %d min %02d s\033[0m\n" \
			"$*" "$$(( elapsed / 60 ))" "$$(( elapsed % 60 ))"; \
	else \
		printf "\033[31m  FAIL %-28s %d min %02d s — $(RUN_DIR)/$*.log\033[0m\n" \
			"$*" "$$(( elapsed / 60 ))" "$$(( elapsed % 60 ))"; \
	fi

run-teacher: | $(RUN_DIR)
	@$(MAKE) $(RUN_STAMPS)
	@echo "Done — 'make show-run' for the summary, $(RUN_DIR)/ for the notebooks"

$(RUN_DIR): ; @mkdir -p $@

# Forget the stamps, keep the notebooks: the next run starts over.
run-again:
	@rm -rf $(RUN_STAMP_DIR)
	@echo "Stamps cleared — the next 'make run-teacher' re-runs everything"

# The smoke test is the same runner at the smallest rung, with no figures.
check-teacher:
	@$(MAKE) run-teacher NOTEBOOK_PROFILE=$(RUN_CHECK_PROFILE) RUN_OUTPUT=off
check-teacher\:%:
	@$(MAKE) run-teacher:$* NOTEBOOK_PROFILE=$(RUN_CHECK_PROFILE) RUN_OUTPUT=off

show-run:
	@printf "  %-28s %-6s %-12s %s\n" "notebook" "state" "duration" "output"
	@printf "  %-28s %-6s %-12s %s\n" "--------" "-----" "--------" "------"
	@total=0; \
	for n in $(NAMES); do \
		if [ -f "$(RUN_STAMP_DIR)/$$n.$(RUN_PROFILE_LABEL)" ]; then s="[OK]"; \
		elif [ -f "$(RUN_DIR)/$$n.ipynb" ]; then s="[FAIL]"; \
		else s="[ -- ]"; fi; \
		if [ -f "$(RUN_DIR)/$$n.time" ]; then \
			t=$$(cat "$(RUN_DIR)/$$n.time"); \
			total=$$(( total + t )); \
			d=$$(printf "%d min %02d s" "$$(( t / 60 ))" "$$(( t % 60 ))"); \
		else d="-"; fi; \
		printf "  %-28s %-6s %-12s %s\n" "$$n" "$$s" "$$d" "$(RUN_DIR)/$$n.ipynb"; \
	done; \
	printf "  %-28s %-6s %d min %02d s  (profile $(RUN_PROFILE_LABEL))\n" \
		"total" "" "$$(( total / 60 ))" "$$(( total % 60 ))"

# ---- check-order: ORDER vs. the sources ----------------------------------
# A name in ORDER with no source is an error (a typo, or a practical renamed
# on one side only); a source ORDER does not name is a warning, or an error
# with ORDER_STRICT=yes. Only defined when ORDER is set; `check` then depends
# on it.
ifneq ($(strip $(ORDER)),)
.PHONY: check-order
check-order:
	@$(SELECT) --format check-order $(if $(ORDER_STRICT),--strict)
check: check-order
endif

# ---- check-resources: the declared Hub resources vs. what the sources load --
# Only defined when the course points RESOURCES_PY at a cs-lab declaration
# module (e.g. src/mycourse/resources.py); `check` then depends on it.
#
# `cs-lab cache check` reads the load_hf_* calls back out of $(SOURCES_DIR) and
# fails when the declaration no longer describes them: a model added to a
# notebook, one that stopped being loaded. It works on the AST, without
# importing, so a resource built at run time is never executed by it — hence
# the second step, which imports the module for real and builds every resource
# object: that is what catches an import error, a typo in a factory argument,
# or a section that no longer loads.
#
# For a new notebook, a skeleton to fill in:
#     cs-lab cache scan $(SOURCES_DIR) --emit <section>
RESOURCES_PY ?=
#: Dotted module path of $(RESOURCES_PY), derived from $(SRC_ROOT).
RESOURCES_MODULE ?= $(subst /,.,$(patsubst $(SRC_ROOT)/%,%,$(basename $(RESOURCES_PY))))
CS_LAB ?= $(PYTHON) cs-lab

#: The revisions the resources are pinned at (`make resources-lock`), next to
#: the declaration; used by shared-env when it exists.
RESOURCES_LOCK ?= $(if $(strip $(RESOURCES_PY)),$(basename $(RESOURCES_PY)).lock)

ifneq ($(strip $(RESOURCES_PY)),)
# resources-lock: pin each declared Hub resource at a commit hash (the Hub is
# asked, for new or changed entries only). UPGRADE=all re-resolves everything,
# UPGRADE="models/gpt2 datasets/org-d" those entries.
.PHONY: resources-lock
resources-lock:
	$(CS_LAB) cache lock --from $(RESOURCES_PY) -o $(RESOURCES_LOCK) \
		$(if $(filter all,$(UPGRADE)),--upgrade,$(if $(UPGRADE),--upgrade $(UPGRADE)))

.PHONY: check-resources
check-resources:
	@$(CS_LAB) cache check $(SOURCES_DIR) --search-path $(SRC_ROOT) \
		--declaration $(RESOURCES_PY)
	@$(PYTHON) python -m $(RESOURCES_MODULE) list >/dev/null
	@echo "$(RESOURCES_MODULE) imports and lists its resources"
check: check-resources
endif

# ---- deployment -----------------------------------------------------------
# Only defined when the course sets SSH_HOST. $(DESTDIR_TP) is copied to
# $(SSH_HOST):$(SSH_PATH); RSYNC_DATA, if set, is symlinked into it as `data`
# first (a directory shared with the rest of the course site).
SSH_HOST ?=
SSH_PATH ?=
#: What of $(DESTDIR_TP) reaches the server. rsync never descends into a
#: directory it was not told to include, so the two variant directories must
#: be listed — without them the notebooks silently stop being deployed.
RSYNC_INCLUDE ?= $(LOCAL_SUBDIR)/ $(COLAB_SUBDIR)/ *.ipynb *.zip *.html
#: Relative to $(DESTDIR_TP): symlinked there as `data` and deployed with the
#: notebooks. Empty means the course ships no data directory.
RSYNC_DATA ?=
#: Bulk data (caches, corpora) deployed separately, by `rsync-data`.
STUDENT_DATA_DIR ?= student-data
SSH_STUDENT_DATA ?=
SSH_STUDENT_DATA_PATH ?=

RSYNC_DATA_LINK := $(if $(RSYNC_DATA),$(DESTDIR_TP)/data)
# The hand-out page, when the course has one: `rsync` deploys $(DESTDIR_TP),
# so it is what builds it — `student` leaves it alone.
RSYNC_INDEX := $(if $(strip $(INDEX_TITLE)),$(INDEX_HTML))
# The solutions under $(DESTDIR_TP), as rsync patterns anchored at its root.
# They come first — rsync stops at the first matching rule — as includes once
# released, as excludes before: a broad RSYNC_INCLUDE (`*.zip`, `*.ipynb`) would
# otherwise ship them early, and --delete-excluded takes them back down from a
# server they reached too soon. SOLUTION_DIR must then be a direct
# sub-directory of $(DESTDIR_TP).
SOLUTION_REL_DIR := $(call under_destdir,$(SOLUTION_DIR))
SOLUTION_REL_ZIP := $(call under_destdir,$(SOLUTION_ZIP))
RSYNC_SOLUTION_PATTERNS := $(if $(SOLUTION_REL_DIR),/$(SOLUTION_REL_DIR)/ /$(SOLUTION_REL_DIR)/**) \
                           $(if $(SOLUTION_REL_ZIP),/$(SOLUTION_REL_ZIP))
RSYNC_ARGS := $(foreach i,$(RSYNC_SOLUTION_PATTERNS),$(if $(SOLUTIONS_RELEASED),--include,--exclude) "$(i)") \
              $(foreach i,$(RSYNC_INCLUDE) $(if $(RSYNC_DATA),data/ data/*),--include "$(i)") \
              $(if $(STUDENT_EXERCISES),--include "/$(EXERCISES_SUBDIR)/" --include "/$(EXERCISES_SUBDIR)/*.pdf") \
              $(if $(strip $(RELEASE_JSON)),--include "/$(call under_destdir,$(RELEASE_JSON))")

ifneq ($(strip $(SSH_HOST)),)
.PHONY: rsync
$(RSYNC_DATA_LINK):
	@mkdir -p $(@D)
	ln -sf $(RSYNC_DATA) $@

rsync: student $(if $(SOLUTIONS_RELEASED),solution) $(RSYNC_DATA_LINK) $(RSYNC_INDEX)
	$(prune_unpublished)
	@echo "=== Synchronizing student notebooks$(if $(SOLUTIONS_RELEASED), and solutions) on $(SSH_HOST) ==="
	@ssh $(SSH_HOST) mkdir -p $(SSH_PATH)
	rsync --copy-unsafe-links -azv $(RSYNC_ARGS) --exclude "*" --delete-excluded \
		$(DESTDIR_TP)/ $(SSH_HOST):$(SSH_PATH)
endif

# `stage`: the same tree as `rsync` deploys, copied to a local directory
# (STAGE_DIR) instead — to look at the site before it goes out.
STAGE_DIR ?=
.PHONY: stage
stage: student $(if $(SOLUTIONS_RELEASED),solution) $(RSYNC_DATA_LINK) $(RSYNC_INDEX)
	$(prune_unpublished)
	@test -n "$(STAGE_DIR)" || { \
		echo "ERROR: STAGE_DIR is not set — name the directory, e.g."; \
		echo "       make stage STAGE_DIR=site/practical"; \
		exit 1; }
	@mkdir -p $(STAGE_DIR)
	rsync --copy-unsafe-links -a $(RSYNC_ARGS) --exclude "*" --delete-excluded \
		$(DESTDIR_TP)/ $(STAGE_DIR)/

# The development targets: `rsync`/`stage` again, in a sub-make building
# $(DEV_DESTDIR_TP) with DEV handed out. Its dependency files, student
# environment and bundle staging get directories of their own, so that neither
# build finds the other's there and takes it for up to date.
DEV_MAKE = $(MAKE) DEV_BUILD=yes DESTDIR_TP=$(DEV_DESTDIR_TP) \
	DEPDIR=$(DEPDIR)-dev STUDENT_ENV_DIR=$(STUDENT_ENV_DIR)-dev BUNDLE_DIR=$(BUNDLE_DIR)-dev

.PHONY: stage-dev
stage-dev:
	+$(DEV_MAKE) stage STAGE_DIR="$(STAGE_DIR)"

ifneq ($(and $(strip $(SSH_HOST)),$(strip $(SSH_PATH_DEV))),)
.PHONY: rsync-dev
rsync-dev:
	+$(DEV_MAKE) rsync SSH_PATH=$(SSH_PATH_DEV)
endif

ifneq ($(strip $(SSH_STUDENT_DATA)),)
.PHONY: rsync-data
rsync-data:
	rsync -azv --progress --partial --delete-excluded \
		$(STUDENT_DATA_DIR)/ $(SSH_STUDENT_DATA):$(SSH_STUDENT_DATA_PATH)
endif

# ---- shared-env: one student environment for a teaching room --------------
# Only defined when the course sets SHARED_ENV_HOST and SHARED_ENV_ROOT. On a
# machine whose home is the same on every room machine (an NFS home, readable
# by the students), it builds the student environment from the release's
# uv.lock, downloads the resources the notebooks load into SHARED_ENV_CACHE,
# and switches SHARED_ENV_ROOT/current (current-dev for the dev site) to it —
# see shared_env.sh. Students then point `cs-lab course init --shared-env` at
# that link instead of installing their own: one copy for the whole room.
# The script runs in a login shell, for the proxy settings a profile may hold,
# and detached there: if the connection drops, the build goes on, and running
# this again follows it to the end (see shared_env.sh).
# ssh hands the remote shell one string: hence the arguments quoted twice (an
# empty one would vanish otherwise).
# Run it before `rsync` hands the release out, so that the release a student
# gets never asks for an environment the room does not have yet.
#
# SHARED_ENV_SYNC: `auto` (the default) syncs when something sent there changed
# since the last sync that succeeded from here — the lock, pyproject.toml,
# resources.py, the script, a SHARED_ENV_* setting; `yes` syncs anyway (an
# environment removed by hand there, a sync made from another checkout); `no`
# never does (no access to the room's machine today): `make deploy
# SHARED_ENV_SYNC=no`. A sync of an unchanged lock is cheap anyway: the room's
# machine finds the environment built and only checks the downloads.
SHARED_ENV_SYNC      ?= auto
SHARED_ENV_HOST      ?=
#: On SHARED_ENV_HOST: relative to the home directory, or absolute.
SHARED_ENV_ROOT      ?=
SHARED_ENV_PYTHON    ?= 3.12
#: CS_LAB_CACHE_PATH on SHARED_ENV_HOST (same rule); empty: no download.
SHARED_ENV_CACHE     ?=
SHARED_ENV_RESOURCES ?= $(RESOURCES_PY)
#: The resource lock sent along (none when the file does not exist).
SHARED_ENV_RESOURCES_LOCK ?= $(wildcard $(RESOURCES_LOCK))
#: Its name in the cache (`cs-lab cache usage`): one per course and site.
SHARED_ENV_REGISTER  ?= $(RELEASE_NAME)-$(SHARED_ENV_LINK)
#: How many environments to keep besides those current and current-dev use.
SHARED_ENV_KEEP      ?= 3
SHARED_ENV_LINK      ?= $(if $(DEV_BUILD),current-dev,current)
#: The uv building it: the version that wrote the lock, by default.
SHARED_ENV_UV         = $(word 2,$(shell uv --version))
#: What release.json says of it, for `cs-lab course init` to use it where it
#: exists: the environment's absolute path (so only for an absolute
#: SHARED_ENV_ROOT, the home directory there being unknown here).
RELEASE_SHARED_ENV   ?= $(if $(filter /%,$(SHARED_ENV_ROOT)),$(SHARED_ENV_ROOT)/$(SHARED_ENV_LINK))
#: And of its model cache (same rule): a folder with its own environment in
#: that room still reads the models from it.
RELEASE_SHARED_CACHE ?= $(if $(filter /%,$(SHARED_ENV_CACHE)),$(SHARED_ENV_CACHE))
#: That room's name in release.json (a folder set up there follows it).
SHARED_ENV_ROOM      ?=
#: Other rooms, after it: `name|env|cache` words, absolute paths, either one
#: empty — another set of machines whose environment / cache exist by other
#: means (or `make shared-env` with SHARED_ENV_HOST & co overridden).
RELEASE_ROOMS        ?=

# release.json is rewritten when those paths change, not only the zip.
ifneq ($(strip $(RELEASE_JSON)),)
RELEASE_SHARED_ENV_STAMP := $(DEPDIR)/release-shared-env
_release_shared := $(strip $(RELEASE_SHARED_ENV)) $(strip $(RELEASE_SHARED_CACHE)) \
	$(strip $(SHARED_ENV_ROOM)) $(strip $(RELEASE_ROOMS))
_shared_env_stamp := $(shell mkdir -p $(DEPDIR) && \
	{ [ "$$(cat $(RELEASE_SHARED_ENV_STAMP) 2>/dev/null)" = "$(strip $(_release_shared))" ] || \
	  echo "$(strip $(_release_shared))" > $(RELEASE_SHARED_ENV_STAMP); })
$(RELEASE_JSON): $(RELEASE_SHARED_ENV_STAMP)
$(RELEASE_SHARED_ENV_STAMP): ;
endif

ifneq ($(and $(strip $(SHARED_ENV_HOST)),$(strip $(SHARED_ENV_ROOT))),)
SHARED_ENV_INCOMING = $(SHARED_ENV_ROOT)/incoming/$(SHARED_ENV_LINK)

ifeq ($(filter $(SHARED_ENV_SYNC),auto yes no),)
$(error SHARED_ENV_SYNC is auto, yes or no, not '$(SHARED_ENV_SYNC)')
endif

#: Runs shared_env.sh there (a fresh copy of it) with SHARED_ENV_ACTION=$(1):
#: a login shell, for the profile (a proxy), which then gives way to the
#: script — exits through it would run ~/.bash_logout, whose last status
#: (Debian's, without clear_console: 1) would replace the script's.
define shared_env_run
ssh $(SHARED_ENV_HOST) mkdir -p "'$(SHARED_ENV_INCOMING)'"
rsync -t $(TP_MK_DIR)shared_env.sh $(SHARED_ENV_HOST):'$(SHARED_ENV_INCOMING)/'
ssh -o ServerAliveInterval=30 $(SHARED_ENV_HOST) env SHARED_ENV_ACTION=$(1) \
	bash -lc "'exec bash \"\$$0\" \"\$$@\"'" "'$(SHARED_ENV_INCOMING)/shared_env.sh'" \
	"'$(SHARED_ENV_ROOT)'" "'$(SHARED_ENV_LINK)'" "'$(SHARED_ENV_PYTHON)'" \
	"'$(SHARED_ENV_CACHE)'" "'$(SHARED_ENV_UV)'" "'$(SHARED_ENV_KEEP)'" \
	"'$(SHARED_ENV_REGISTER)'"
endef

# Looking after it: what is there, the running build, what a killed one left.
.PHONY: shared-env-status shared-env-log shared-env-log-dev shared-env-clean
shared-env-status:
	$(call shared_env_run,status)
shared-env-log:
	$(call shared_env_run,log)
shared-env-log-dev:
	+$(DEV_MAKE) shared-env-log
shared-env-clean:
	$(call shared_env_run,clean)

#: The last sync that succeeded (DEPDIR is per site: dev has its own).
SHARED_ENV_DONE := $(DEPDIR)/shared-env.done
#: The settings it was made with: a change syncs again.
SHARED_ENV_SETTINGS_STAMP := $(DEPDIR)/shared-env.settings

.PHONY: shared-env shared-env-dev
ifeq ($(SHARED_ENV_SYNC),no)
shared-env:
	@echo "=== Shared environment on $(SHARED_ENV_HOST): not synced (SHARED_ENV_SYNC=no) ==="
else
_shared_env_settings := $(SHARED_ENV_HOST) $(SHARED_ENV_ROOT) $(SHARED_ENV_LINK) \
	$(SHARED_ENV_PYTHON) $(SHARED_ENV_CACHE) $(SHARED_ENV_UV) $(SHARED_ENV_KEEP) \
	$(SHARED_ENV_REGISTER)
_shared_env_stamp := $(shell mkdir -p $(DEPDIR) && \
	{ [ "$$(cat $(SHARED_ENV_SETTINGS_STAMP) 2>/dev/null)" = "$(strip $(_shared_env_settings))" ] || \
	  echo "$(strip $(_shared_env_settings))" > $(SHARED_ENV_SETTINGS_STAMP); })
$(SHARED_ENV_SETTINGS_STAMP): ;
.PHONY: _shared_env_force
_shared_env_force: ;

shared-env: $(SHARED_ENV_DONE)
	@echo "=== Shared environment on $(SHARED_ENV_HOST): $(SHARED_ENV_ROOT)/$(SHARED_ENV_LINK) in sync$(if $(filter auto,$(SHARED_ENV_SYNC)), (SHARED_ENV_SYNC=yes to sync anyway)) ==="

$(SHARED_ENV_DONE): $(BUNDLE_PYPROJECT) $(BUNDLE_LOCK) $(SHARED_ENV_RESOURCES) \
		$(SHARED_ENV_RESOURCES_LOCK) \
		$(TP_MK_DIR)shared_env.sh $(SHARED_ENV_SETTINGS_STAMP) \
		$(if $(filter yes,$(SHARED_ENV_SYNC)),_shared_env_force)
	@echo "=== Shared environment on $(SHARED_ENV_HOST): $(SHARED_ENV_ROOT)/$(SHARED_ENV_LINK) ==="
	ssh $(SHARED_ENV_HOST) mkdir -p "'$(SHARED_ENV_INCOMING)'"
	rsync -t $(BUNDLE_PYPROJECT) $(BUNDLE_LOCK) $(SHARED_ENV_HOST):'$(SHARED_ENV_INCOMING)/'
	$(if $(strip $(SHARED_ENV_RESOURCES)),rsync -t $(SHARED_ENV_RESOURCES) $(SHARED_ENV_HOST):'$(SHARED_ENV_INCOMING)/resources.py')
	$(if $(strip $(SHARED_ENV_RESOURCES_LOCK)),rsync -t $(SHARED_ENV_RESOURCES_LOCK) $(SHARED_ENV_HOST):'$(SHARED_ENV_INCOMING)/resources.lock',ssh $(SHARED_ENV_HOST) rm -f "'$(SHARED_ENV_INCOMING)/resources.lock'")
	$(call shared_env_run,build)
	@mkdir -p $(@D) && touch $@
endif

shared-env-dev:
	+$(DEV_MAKE) shared-env
endif

# ---- publish-git: the student tree in a public git repository -------------
# Only defined when the course sets GIT_PUBLISH_URL. Two things a directory of
# .ipynb files served over HTTPS cannot do: be opened in Google Colab — which
# imports a notebook from GitHub, Drive or a gist, never from a URL of its own
# choosing — and be updated in place by a student, `git pull` rather than one
# more download of the zip.
#
# The published tree mirrors $(DESTDIR_TP): $(LOCAL_SUBDIR)/, $(COLAB_SUBDIR)/
# and, once PUBLISH_SOLUTIONS says so, the corrigé; plus, unless
# GIT_PUBLISH_ENV says no, the uv environment the bundle ships (pyproject.toml,
# uv.lock, README.md, $(BUNDLE_EXTRA)) at its root, so that a clone is a working
# project: `uv sync`. That mirroring is also what makes the Colab URLs of
# `make manifest` correct, since they are built from GIT_PUBLISH_URL.
#
# `publish-git` stages and COMMITS; it never pushes. `publish-git-push` pushes,
# and does nothing else — what reaches that repository is what the students
# read, so making it public is a step of its own:
#
#     make publish-git
#     git -C $(GIT_PUBLISH_DIR) show --stat      # read it
#     make publish-git-push
#
# A git history keeps what it was given: a file published once stays in it even
# after a later run removes it from the tip — worth a thought before turning
# PUBLISH_SOLUTIONS on.
GIT_PUBLISH_URL        ?=
GIT_PUBLISH_BRANCH     ?= main
#: The working clone, kept between runs — it may hold a commit that has not
#: been pushed, so `clean` leaves it alone. Ignore it in the course's own
#: repository.
GIT_PUBLISH_DIR        ?= outputs/git-publish
#: Where the tree is staged before being mirrored into the clone.
GIT_PUBLISH_STAGE      ?= $(BUNDLE_DIR)/git-publish
#: Ship the uv environment at the root of the repository (the bundle, unzipped).
GIT_PUBLISH_ENV        ?= yes
#: Ship the notebooks themselves. Defaults to BUNDLE_NOTEBOOKS: a course that
#: hands the notebooks out one by one rather than in the archive usually means
#: it of every archive, this repository included. Set it to `yes` to publish an
#: env-only zip but a repository with the notebooks — which is what the Colab
#: links of `make manifest` need (they open a notebook from GitHub).
GIT_PUBLISH_NOTEBOOKS  ?= $(BUNDLE_NOTEBOOKS)
GIT_PUBLISH_README     ?= $(STUDENT_README)
#: More files at the root of the published tree, under their own names.
GIT_PUBLISH_EXTRA      ?=
#: Paths the mirror never adds, changes or removes: they belong to the
#: published repository itself, not to this build.
GIT_PUBLISH_PRESERVE   ?= .git .gitignore .github LICENSE
GIT_PUBLISH_CLONE_ARGS ?=
#: Recursive (`=`, not `:=`): git then runs only when a publish happens, not on
#: every make in every course.
GIT_PUBLISH_SOURCE_REV  = $(shell git rev-parse --short HEAD 2>/dev/null)
GIT_PUBLISH_MESSAGE    ?= $(if $(GIT_PUBLISH_SOURCE_REV),Update the practicals (source $(GIT_PUBLISH_SOURCE_REV)),Update the practicals)

ifeq ($(filter $(GIT_PUBLISH_ENV),no No NO false False FALSE 0 off Off OFF),)
GIT_PUBLISH_WITH_ENV := yes
else
GIT_PUBLISH_WITH_ENV :=
endif

ifeq ($(filter $(GIT_PUBLISH_NOTEBOOKS),no No NO false False FALSE 0 off Off OFF),)
GIT_PUBLISH_WITH_NOTEBOOKS := yes
else
GIT_PUBLISH_WITH_NOTEBOOKS :=
endif
# The corrigé travels only once it is released, like it does to the server.
GIT_PUBLISH_SOLUTION_REL := $(if $(GIT_PUBLISH_WITH_NOTEBOOKS),$(if $(SOLUTIONS_RELEASED),$(SOLUTION_REL_DIR)))
GIT_PUBLISH_EXCLUDES := $(foreach p,$(GIT_PUBLISH_PRESERVE),--exclude "/$(p)")

ifneq ($(strip $(GIT_PUBLISH_URL)),)
GIT_PUBLISH_ENV_FILES := $(if $(GIT_PUBLISH_WITH_ENV),\
	$(BUNDLE_PYPROJECT) $(BUNDLE_LOCK) $(GIT_PUBLISH_README) $(BUNDLE_EXTRA))
GIT_PUBLISH_NOTEBOOK_FILES := $(if $(GIT_PUBLISH_WITH_NOTEBOOKS),$(STUDENT_LOCAL) $(STUDENT_COLAB))
GIT_PUBLISH_SOLUTION_FILES := $(if $(GIT_PUBLISH_SOLUTION_REL),$(SOLUTION_LOCAL) $(SOLUTION_COLAB))
GIT_PUBLISH_SOLUTION_STAGE := $(GIT_PUBLISH_STAGE)/$(GIT_PUBLISH_SOLUTION_REL)
# The hand-out page, when the course has one: the published tree mirrors
# $(DESTDIR_TP), and its Colab links are the absolute ones built from
# $(GIT_PUBLISH_URL), so it is the same page here as on the server.
GIT_PUBLISH_INDEX := $(if $(strip $(INDEX_TITLE)),$(INDEX_HTML))

.PHONY: publish-git publish-git-push
# The notebooks are named one by one, never a directory: the `data` symlink
# `make rsync` leaves in $(DESTDIR_TP), and any .ipynb_checkpoints/, then have
# no way into the published repository.
publish-git: $(GIT_PUBLISH_NOTEBOOK_FILES) $(GIT_PUBLISH_SOLUTION_FILES) \
		$(GIT_PUBLISH_ENV_FILES) $(GIT_PUBLISH_EXTRA) $(GIT_PUBLISH_INDEX)
	@rm -rf $(GIT_PUBLISH_STAGE)
	@mkdir -p $(GIT_PUBLISH_STAGE)
	$(if $(GIT_PUBLISH_WITH_NOTEBOOKS),@mkdir -p $(GIT_PUBLISH_STAGE)/$(LOCAL_SUBDIR) $(GIT_PUBLISH_STAGE)/$(COLAB_SUBDIR))
	$(if $(GIT_PUBLISH_WITH_NOTEBOOKS),@cp $(STUDENT_LOCAL) $(GIT_PUBLISH_STAGE)/$(LOCAL_SUBDIR)/)
	$(if $(GIT_PUBLISH_WITH_NOTEBOOKS),@cp $(STUDENT_COLAB) $(GIT_PUBLISH_STAGE)/$(COLAB_SUBDIR)/)
	$(if $(GIT_PUBLISH_SOLUTION_REL),@mkdir -p $(GIT_PUBLISH_SOLUTION_STAGE)/$(LOCAL_SUBDIR) $(GIT_PUBLISH_SOLUTION_STAGE)/$(COLAB_SUBDIR))
	$(if $(GIT_PUBLISH_SOLUTION_REL),@cp $(SOLUTION_LOCAL) $(GIT_PUBLISH_SOLUTION_STAGE)/$(LOCAL_SUBDIR)/)
	$(if $(GIT_PUBLISH_SOLUTION_REL),@cp $(SOLUTION_COLAB) $(GIT_PUBLISH_SOLUTION_STAGE)/$(COLAB_SUBDIR)/)
	$(if $(GIT_PUBLISH_WITH_ENV),@cp $(BUNDLE_PYPROJECT) $(GIT_PUBLISH_STAGE)/pyproject.toml)
	$(if $(GIT_PUBLISH_WITH_ENV),@cp $(BUNDLE_LOCK) $(GIT_PUBLISH_STAGE)/uv.lock)
	$(if $(GIT_PUBLISH_WITH_ENV),@cp $(GIT_PUBLISH_README) $(GIT_PUBLISH_STAGE)/README.md)
	$(if $(GIT_PUBLISH_WITH_ENV),$(if $(BUNDLE_EXTRA),@cp $(BUNDLE_EXTRA) $(GIT_PUBLISH_STAGE)/))
	$(if $(GIT_PUBLISH_EXTRA),@cp $(GIT_PUBLISH_EXTRA) $(GIT_PUBLISH_STAGE)/)
	$(if $(GIT_PUBLISH_INDEX),@cp $(GIT_PUBLISH_INDEX) $(GIT_PUBLISH_STAGE)/)
	@set -e; \
	dir="$(GIT_PUBLISH_DIR)"; branch="$(GIT_PUBLISH_BRANCH)"; \
	if [ ! -d "$$dir/.git" ]; then \
		echo "=== Cloning $(GIT_PUBLISH_URL) into $$dir ==="; \
		git clone $(GIT_PUBLISH_CLONE_ARGS) "$(GIT_PUBLISH_URL)" "$$dir"; \
	fi; \
	git -C "$$dir" remote set-url origin "$(GIT_PUBLISH_URL)"; \
	git -C "$$dir" fetch --quiet origin; \
	if git -C "$$dir" show-ref --verify --quiet "refs/heads/$$branch"; then \
		git -C "$$dir" checkout --quiet "$$branch"; \
		if git -C "$$dir" show-ref --verify --quiet "refs/remotes/origin/$$branch"; then \
			git -C "$$dir" merge --ff-only --quiet "origin/$$branch" || \
				echo "publish-git: $$dir is ahead of origin/$$branch — left as it is"; \
		fi; \
	elif git -C "$$dir" show-ref --verify --quiet "refs/remotes/origin/$$branch"; then \
		git -C "$$dir" checkout --quiet -b "$$branch" "origin/$$branch"; \
	else \
		git -C "$$dir" symbolic-ref HEAD "refs/heads/$$branch"; \
	fi; \
	rsync -a --delete $(GIT_PUBLISH_EXCLUDES) "$(GIT_PUBLISH_STAGE)/" "$$dir/"; \
	git -C "$$dir" add -A; \
	if git -C "$$dir" diff --cached --quiet; then \
		echo "publish-git: nothing changed"; \
	else \
		git -C "$$dir" commit -q -m "$(GIT_PUBLISH_MESSAGE)"; \
		git -C "$$dir" --no-pager log --oneline -1; \
	fi; \
	if git -C "$$dir" show-ref --verify --quiet "refs/remotes/origin/$$branch"; then \
		ahead=$$(git -C "$$dir" rev-list --count "origin/$$branch..$$branch"); \
	else \
		ahead=$$(git -C "$$dir" rev-list --count "$$branch" 2>/dev/null || echo 0); \
	fi; \
	if [ "$$ahead" -gt 0 ]; then \
		echo "publish-git: $$ahead commit(s) waiting — read them with 'git -C $$dir show --stat', publish with 'make publish-git-push'"; \
	fi
	@rm -rf $(GIT_PUBLISH_STAGE)

publish-git-push:
	@test -d $(GIT_PUBLISH_DIR)/.git || { \
		echo "ERROR: no clone at $(GIT_PUBLISH_DIR) — run 'make publish-git' first"; \
		exit 1; }
	git -C $(GIT_PUBLISH_DIR) push origin $(GIT_PUBLISH_BRANCH)
endif

# ---- practicals manifest --------------------------------------------------
# A JSON description of the practicals — id, display name, the files each one
# produces and the URL they are served from — for whatever announces them: a
# slide deck's index page, a course site. See manifest.py for the schema.
#
# It reads the sources' headers and builds nothing, so the consumer can refresh
# it before every one of its own builds. Nothing happens unless MANIFEST names
# a file to write:
#
#     make manifest MANIFEST=../slides/practicals.json \
#                   MANIFEST_RELATIVE_TO=host:/srv/course/slides
#
MANIFEST              ?=
# Where the notebooks are served from, as the manifest's reader sees them.
# Either said outright, or worked out from the two deployment paths: $(SSH_PATH)
# is where `make rsync` puts the notebooks, MANIFEST_RELATIVE_TO where the
# reader puts itself.
MANIFEST_BASE_URL     ?=
MANIFEST_RELATIVE_TO  ?=
# Labels the reader shows for the two variants of each notebook.
MANIFEST_LOCAL_LABEL  ?= Notebook
MANIFEST_COLAB_LABEL  ?= Colab
MANIFEST_SOLUTION_LABEL       ?= Solution
MANIFEST_SOLUTION_COLAB_LABEL ?= Solution (Colab)
# Header keys (under jupyter.metadata) holding a practical's display name and
# its one-line description. A source without them keeps its file name and has
# no description.
MANIFEST_NAME_KEY        ?= practical_name
MANIFEST_DESCRIPTION_KEY ?= practical_description

# The Colab entries get an absolute URL — opening the notebook in Colab rather
# than downloading it — as soon as the course publishes to a public GitHub
# repository ($(GIT_PUBLISH_URL), see `publish-git` above). Nothing to set here:
# the paths line up because `publish-git` mirrors $(DESTDIR_TP), and a second
# place to write the URL is a second place for it to go stale. A repository
# elsewhere than GitHub leaves the entries relative, with a word on stderr —
# Colab imports from GitHub, Drive or a gist only.
# Nothing to open in Colab when the repository carries no notebooks
# (GIT_PUBLISH_NOTEBOOKS), so the entries then stay relative.
MANIFEST_COLAB_GIT_ARGS = $(if $(GIT_PUBLISH_WITH_NOTEBOOKS),$(if $(strip $(GIT_PUBLISH_URL)),\
	--colab-git-url "$(GIT_PUBLISH_URL)" --colab-git-branch "$(GIT_PUBLISH_BRANCH)"))

# The archives and, once PUBLISH_SOLUTIONS says so, the solutions: whatever of
# them lives under $(DESTDIR_TP), so is served from the same base URL. Held in
# variables rather than written inline: a `$(if ...)` argument is cut at its
# first comma, and a label may well have one.
MANIFEST_BUNDLE_ARGS := \
	$(if $(call under_destdir,$(ZIP)),--bundle "student=$(call under_destdir,$(ZIP))") \
	$(if $(SOLUTIONS_RELEASED),$(if $(SOLUTION_REL_ZIP),--bundle "solution=$(SOLUTION_REL_ZIP)"))
MANIFEST_SOLUTION_ARGS = --solution-subdir "$(SOLUTION_REL_DIR)" \
	--solution-label "$(MANIFEST_SOLUTION_LABEL)" \
	--solution-colab-label "$(MANIFEST_SOLUTION_COLAB_LABEL)" \
	--solutions-default $(if $(SOLUTIONS_PUBLISHED),yes,no) $(SOLUTIONS_ARGS)

MANIFEST_EXERCISES_ARGS = --exercises-dir "$(EXERCISES_DIR)" \
	--exercises-subdir "$(EXERCISES_SUBDIR)" \
	--exercises-label "$(MANIFEST_EXERCISES_LABEL)" \
	--exercises-solution-label "$(MANIFEST_EXERCISES_SOLUTION_LABEL)"

# What describes the practicals, whoever the reader is. `manifest` adds the
# base URL of its own reader; `index` (below) writes the same list for a reader
# sitting in $(DESTDIR_TP) itself, so it adds nothing.
MANIFEST_COMMON_ARGS = --sources $(SOURCES_DIR) $(ORDER_ARGS) --local-subdir "$(LOCAL_SUBDIR)" \
	$(if $(strip $(HELD_BACK_NAMES)),--exclude "$(strip $(HELD_BACK_NAMES))") \
	--colab-subdir "$(COLAB_SUBDIR)" --name-key "$(MANIFEST_NAME_KEY)" \
	--description-key "$(MANIFEST_DESCRIPTION_KEY)" \
	--local-label "$(MANIFEST_LOCAL_LABEL)" \
	--colab-label "$(MANIFEST_COLAB_LABEL)" \
	$(MANIFEST_COLAB_GIT_ARGS) \
	$(MANIFEST_BUNDLE_ARGS) \
	$(if $(SOLUTION_REL_DIR),$(MANIFEST_SOLUTION_ARGS)) \
	$(if $(EXERCISE_SOURCES),$(MANIFEST_EXERCISES_ARGS))

.PHONY: manifest
manifest:
	@test -n "$(MANIFEST)" || { \
		echo "ERROR: MANIFEST is not set — name the file to write, e.g."; \
		echo "       make manifest MANIFEST=../slides/practicals.json"; \
		exit 1; }
	@$(PYTHON) python -m jupytext_notebook_helper.manifest \
		$(MANIFEST_COMMON_ARGS) --output $(MANIFEST) \
		$(if $(MANIFEST_BASE_URL),--base-url "$(MANIFEST_BASE_URL)") \
		$(if $(MANIFEST_RELATIVE_TO),--deploy-path "$(if $(strip $(SSH_HOST)),$(strip $(SSH_HOST)):)$(SSH_PATH)" \
			--relative-to "$(MANIFEST_RELATIVE_TO)")

# ---- index.html: the page that hands the practicals out -------------------
# A directory listing is not a hand-out — it shows every .ipynb, the zip and
# the variant directories in server order, with no word on what to open first.
# Setting INDEX_TITLE turns on an index page written at the root of
# $(DESTDIR_TP), from the same description `manifest` writes: the archives to
# download, then one row per practical (name, description, one link per
# variant).
#
# `make index` builds it, and so do the two targets that publish it, `rsync`
# and `publish-git`. `student` does NOT: the page is about handing the
# notebooks out, not about building them, and a course that wants it on every
# build says so in one line:
#
#     student: index
#
#     INDEX_TITLE := Reinforcement learning — practicals
#     INDEX_INTRO := sources/index-intro.html   # a fragment, inserted verbatim
#
INDEX_ZIPS := $(ZIP) $(if $(SOLUTIONS_RELEASED),$(SOLUTION_ZIP))
# Held in a variable rather than written inline: a `$(if ...)` argument is cut
# at its first comma, and a label may well have one.
INDEX_LABEL_ARGS := \
	$(if $(INDEX_STUDENT_LABEL),--bundle-label "student=$(INDEX_STUDENT_LABEL)") \
	$(if $(INDEX_SOLUTION_LABEL),--bundle-label "solution=$(INDEX_SOLUTION_LABEL)")

.PHONY: index
index: $(INDEX_HTML)

# Rebuilt when a source header changes (the names and descriptions), when the
# introduction does, or when an archive does (its size is on the page). The
# page itself is only rewritten when its bytes change, so an unchanged course
# leaves the file — and everything keyed off its timestamp — alone.
$(INDEX_HTML): $(PY_NOTEBOOKS) $(EXERCISE_SOURCES) $(INDEX_INTRO) $(INDEX_ZIPS) \
		$(INDEX_GROUPS)
	@test -n "$(INDEX_TITLE)" || { \
		echo "ERROR: INDEX_TITLE is not set — name the page, e.g."; \
		echo "       INDEX_TITLE := Reinforcement learning — practicals"; \
		exit 1; }
	@mkdir -p $(@D)
	@$(PYTHON) python -m jupytext_notebook_helper.manifest \
		$(MANIFEST_COMMON_ARGS) --output $(INDEX_MANIFEST) >/dev/null
	@$(PYTHON) python -m jupytext_notebook_helper.index \
		--manifest $(INDEX_MANIFEST) --output $@ \
		--title "$(INDEX_TITLE)" --lang "$(INDEX_LANG)" \
		$(if $(INDEX_INTRO),--intro "$(INDEX_INTRO)") \
		$(if $(INDEX_GROUPS),--groups "$(INDEX_GROUPS)") \
		$(if $(INDEX_FOOTER),--footer "$(INDEX_FOOTER)") \
		$(INDEX_LABEL_ARGS)

# ---- outline ----------------------------------------------------------
# Per-notebook table of contents (headers + print_header() calls) with each
# [[student]]/[[assert]] marker nested under the section it appears in — a
# quick read of what a notebook covers and what it still leaves for the
# student. Reads the sources only, builds nothing.
# `make outline OUTLINE_NAMES=<name>` (or several, space-separated) restricts
# it to those notebooks; not called NAMES, which already lists every source.
# OUTLINE_GROUPS, a JSON file, lists them under headings instead (the lecture
# each one goes with, say — see jupytext_notebook_helper/outline.py). A course
# that generates it adds the rule as a prerequisite: `outline: $(OUTLINE_GROUPS)`.
OUTLINE_NAMES ?=
OUTLINE_GROUPS ?=

.PHONY: outline
outline:
	@$(PYTHON) python -m jupytext_notebook_helper.outline \
		--sources $(SOURCES_DIR) $(ORDER_ARGS) \
		$(if $(OUTLINE_GROUPS),--groups $(OUTLINE_GROUPS)) $(OUTLINE_NAMES)

# ---- help -----------------------------------------------------------------
# One section per kind of work. A course adds its own section by defining and
# EXPORTING HELP_PROJECT (printed last):
#
#     define HELP_PROJECT
#     Corpus
#       lotte-corpus     build the LoTTE tarball
#     endef
#     export HELP_PROJECT
HELP_PROJECT ?=

# The optional entries. They live in their own variables because a `$(if ...)`
# argument is split on the FIRST comma: written inline, a line of prose would be
# cut at its first comma, whereas a `$(VAR)` reference is one token and is
# expanded only afterwards.
define HELP_RESOURCES
  check-resources  check $(RESOURCES_PY) against the load_hf_* calls in
                   $(SOURCES_DIR)/ (cs-lab cache check), then import it for real
                   and build every resource. Run by 'check'. A skeleton for a
                   new notebook: cs-lab cache scan $(SOURCES_DIR) --emit <section>
  resources-lock   pin the resources at commit hashes in $(RESOURCES_LOCK)
                   (new entries only; UPGRADE=all, or UPGRADE="models/<id> ...")
endef

define HELP_ORDER
  check-order      check ORDER against $(SOURCES_DIR)/: a name with no source
                   fails, a source it leaves out warns (fails with
                   ORDER_STRICT=yes). Run by 'check'.
endef

define HELP_RSYNC
  rsync            deploy $(DESTDIR_TP)/ to $(SSH_HOST):$(SSH_PATH)
                   (solutions too with PUBLISH_SOLUTIONS=yes, now: $(PUBLISH_SOLUTIONS))
endef

define HELP_RSYNC_DEV
  rsync-dev        the same, DEV practicals too, built in $(DEV_DESTDIR_TP)/,
                   to $(SSH_HOST):$(SSH_PATH_DEV)
endef

define HELP_RSYNC_DATA
  rsync-data       deploy $(STUDENT_DATA_DIR)/ to $(SSH_STUDENT_DATA)
endef

define HELP_SHARED_ENV
  shared-env       the student environment of the release, built on
                   $(SHARED_ENV_HOST):$(SHARED_ENV_ROOT)/current, with the
                   resources in $(or $(SHARED_ENV_CACHE),(no SHARED_ENV_CACHE: none)),
                   at the revisions of $(or $(SHARED_ENV_RESOURCES_LOCK),(no resource lock): main's)
                   (lock registered there as $(SHARED_ENV_REGISTER))
  shared-env-dev   the same for the dev site: .../current-dev
                   (only when something changed since the last sync:
                   SHARED_ENV_SYNC=yes to sync anyway, =no to skip it)
  shared-env-status  the links, the environments there, the builds
  shared-env-log   follow the running build to its end (-dev: the dev one's)
  shared-env-clean what a killed build left there, and old environments
endef

define HELP_PUBLISH_GIT
  publish-git      mirror $(DESTDIR_TP)/ into a clone of $(GIT_PUBLISH_URL)
                   ($(GIT_PUBLISH_DIR)) and commit — it never pushes
                   (solutions too with PUBLISH_SOLUTIONS=yes, now: $(PUBLISH_SOLUTIONS))
  publish-git-push push $(GIT_PUBLISH_BRANCH) there, and nothing else
endef

define HELP_TEXT

Build
  student          student notebooks (local + Colab) + uv zip
  teacher          teacher notebooks (local + Colab, with solutions)
  solution         student-facing solution / corrigé (local + Colab, with
                   solutions, no instructor cells/markers/tag comments)$(if $(SOLUTION_ZIP),
                   + $(SOLUTION_ZIP))
  exercises        the Typst exercise sheets of $(EXERCISES_DIR)/ (student + with
                   solutions); also built by student / teacher / solution
  bundle           the uv-ready zip(s) only$(if $(BUNDLE_WITH_NOTEBOOKS),, (student: env only, no notebooks))$(if $(strip $(RELEASE_JSON)),
                   + $(RELEASE_JSON), what a student's folder updates to)
  all              student + teacher
  index            the hand-out page at $(INDEX_HTML): the archives to
                   download, then one row per practical with a link per
                   variant.$(if $(strip $(INDEX_TITLE)), Built by 'rsync' and 'publish-git'; not by
                   'student' — add 'student: index' to build it there too., Set INDEX_TITLE to turn it on.)
  manifest         JSON description of the practicals (ids, names, files, URL)
                   for whatever announces them — reads the headers only, builds
                   no notebook. Needs MANIFEST=<file>; MANIFEST_BASE_URL or
                   MANIFEST_RELATIVE_TO says where they are served from.
                   A practical says in its own header whether it is listed
                   ('publish:') and whether its corrigé is ('solution:').
  outline          per-notebook table of contents (headers + print_header())
                   with each [[student]]/[[assert]] marker nested under its
                   section — reads the sources only, builds no notebook.
                     OUTLINE_NAMES=<name> [<name> ...]  restrict to these
                   In ORDER when the course sets it, else by file name.
  clean            remove generated notebooks, $(TEACHER_DIR)/, zip, $(DEPDIR), $(TESTED_DIR)

What is handed out
  show-selection   which practicals are published, and which release their
                   corrigé — from each source's own header ('publish:',
                   'solution:'), with SOLUTIONS, then PUBLISH_SOLUTIONS (now: $(PUBLISH_SOLUTIONS)),
                   as the default for a header that says nothing.$(if $(HELD_BACK_NAMES),
                   Held back right now: $(HELD_BACK_NAMES).)

Check the sources (run them as scripts, pass/fail)
  check            run every source with internal imports RESOLVED (the exact
                   inlined code students get) at profile $(CHECK_PROFILE), output
                   $(CHECK_OUTPUT); pass/fail under $(RESOLVED_DIR)/. The gate that
                   matches the built notebooks.
                     CHECK_PROFILE / CHECK_OUTPUT / CHECK_TIMEOUT to adjust
  check:<name>     a single source (e.g. make check:$(firstword $(NAMES)))
  check-raw        every source as a plain script (imports the full $(SRC_ROOT)/):
                   faster and looser, for early debugging; misses inlining bugs
  check-raw:<name> raw run of a single source
  show-tests       last 'check' pass/fail per source
  show-raw         last 'check-raw' pass/fail per source
  check-bundle     verify the zip resolves with uv (no install)
  check-exercises  compile every exercise sheet, with and without solutions
                   (run by 'check' when $(EXERCISES_DIR)/ has sheets)$(if $(RESOURCES_PY),
$(HELP_RESOURCES))$(if $(strip $(ORDER)),
$(HELP_ORDER))

Run the teacher notebooks (execute them, keep the result)
  run-teacher      every teacher notebook through Jupyter, at profile
                   '$(RUN_PROFILE_LABEL)'; executed notebooks and logs in $(RUN_DIR)/.
                   A notebook is re-run when its source changed, when the
                   profile changed, or when the last run failed — otherwise
                   it is skipped.
                     NOTEBOOK_PROFILE  fast-test|small|low-gpu|high-gpu;
                                       unset (the default) auto-detects
                     RUN_TIMEOUT       seconds before a notebook is given up
                     RUN_OUTPUT        notebook|console|off (now: $(RUN_OUTPUT))
  run-teacher:<name>  same, for one notebook
  check-teacher    the same runner as a smoke test: NOTEBOOK_PROFILE=$(RUN_CHECK_PROFILE)
                   and no figures. 'check-teacher:<name>' for one.
  run-again        forget the stamps, keep the notebooks
  show-run         state, duration and path, per notebook

Edit
  lab              JupyterLab on the teacher notebooks (built first)
  lab-test         same, at profile $(LAB_PROFILE): reduced datasets and training,
                   figures still shown$(if $(or $(SSH_HOST),$(SSH_STUDENT_DATA),$(SHARED_ENV_HOST),$(GIT_PUBLISH_URL)),

Deploy)$(if $(SSH_HOST),
$(HELP_RSYNC))$(if $(and $(SSH_HOST),$(SSH_PATH_DEV)),
$(HELP_RSYNC_DEV))$(if $(SSH_STUDENT_DATA),
$(HELP_RSYNC_DATA))$(if $(and $(SHARED_ENV_HOST),$(SHARED_ENV_ROOT)),
$(HELP_SHARED_ENV))$(if $(GIT_PUBLISH_URL),
$(HELP_PUBLISH_GIT))
endef
export HELP_TEXT

define HELP_FOOTER

Layout: $(LOCAL_SUBDIR)/<name>.ipynb and $(COLAB_SUBDIR)/<name>.ipynb in each output
        directory — student: $(DESTDIR_TP), teacher: $(TEACHER_DIR),
        solution: $(SOLUTION_DIR)

Sources: $(NAMES)
endef
export HELP_FOOTER

# Colours, when the output is a terminal and NO_COLOR is unset
# (https://no-color.org): a section title in bold, a target (or variable) in
# cyan, a "Label:" in bold. HELP_COLOR=yes|no forces it either way.
HELP_COLOR ?= auto
define HELP_AWK
/^[^ ]/ { if (match($$0, /^[^:]+:/)) print b substr($$0, 1, RLENGTH) r substr($$0, RLENGTH + 1); else print b $$0 r; next }
/^  [^ ]/ { t = substr($$0, 3); n = index(t, "  "); if (!n) n = index(t " ", " "); print "  " c substr(t, 1, n - 1) r substr(t, n); next }
{ print }
endef
export HELP_AWK

.PHONY: help
help:
	@if [ "$(HELP_COLOR)" = yes ] || { [ "$(HELP_COLOR)" = auto ] && [ -t 1 ] && [ -z "$$NO_COLOR" ]; }; then \
		b=$$(printf '\033[1m'); c=$$(printf '\033[36m'); r=$$(printf '\033[0m'); \
	else b=; c=; r=; fi; \
	{ echo "Practicals (jupytext-notebook-helper) — make targets"; \
	  printf '%s\n' "$$HELP_TEXT"; \
	  [ -z "$$HELP_PROJECT" ] || printf '\n%s\n' "$$HELP_PROJECT"; \
	  printf '%s\n' "$$HELP_FOOTER"; \
	} | awk -v b="$$b" -v c="$$c" -v r="$$r" "$$HELP_AWK"

# ---- bookkeeping ----
# Auto-dependency files (listing the internal src/ modules inlined into each
# notebook) are written as a side effect of the filter (--depdir) and only
# *included* to add extra prerequisites — they are NOT prerequisites themselves
# (otherwise rewriting them on each build would make the build non-idempotent).
$(DEPDIR): ; @mkdir -p $@
$(TESTED_DIR): ; @mkdir -p $@
$(RESOLVED_DIR): ; @mkdir -p $@
-include $(wildcard $(DEPFILES))
