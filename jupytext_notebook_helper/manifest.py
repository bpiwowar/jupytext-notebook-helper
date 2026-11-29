"""Describe the practicals as JSON, for whatever publishes them.

A course's notebooks are built here, but they are *announced* somewhere else —
a slide deck's index page, a course site, a syllabus. That consumer needs three
things this directory knows and it does not: which practicals exist, what each
one is called, and the URL each of its files ends up at. Writing them by hand
on the other side means a list that silently rots.

So this module writes them out::

    {
      "version": 1,
      "baseUrl": "../lab/",
      "bundles": [
        { "id": "student",  "path": "tp-uv.zip" },
        { "id": "solution", "path": "tp-uv-solution.zip" }
      ],
      "practicals": [
        { "id": "lora-sft",
          "name": "Affinage LoRA d'un décodeur",
          "description": "Adapter un décodeur sur un corpus d'instructions",
          "files": [
            { "label": "Notebook", "path": "local/lora-sft.ipynb" },
            { "label": "Colab",    "path": "colab/lora-sft.ipynb",
              "url": "https://colab.research.google.com/github/o/r/blob/main/colab/lora-sft.ipynb" },
            { "label": "Corrigé",  "path": "solution/local/lora-sft.ipynb",
              "solution": true }
          ] }
      ]
    }

``path`` is relative to ``baseUrl``, which is where ``make rsync`` puts the
notebooks as seen from the consumer. It is either given outright
(``--base-url``) or worked out from the two deployment paths
(``--deploy-path``, ``--relative-to``), so that neither side carries a URL it
cannot check.

A Colab entry may carry a ``url`` as well: absolute, and used instead of
``baseUrl + path``. Google Colab imports a notebook from GitHub, Drive or a
gist — never from an ``.ipynb`` served over plain HTTPS — so the link has to
leave the deploy server and point at the public repository ``make publish-git``
mirrors the notebooks into (``--colab-git-url``). ``path`` stays either way, so
a reader that knows nothing of ``url`` is unaffected.

``bundles`` lists the course-wide archives (``--bundle id=path``), with paths
relative to ``baseUrl`` too; the reader supplies the wording, keyed by ``id``.
The solution notebooks (``--solution-subdir``) are listed only when given —
that is how a course keeps its corrigé unannounced until it is released — and
each such file carries ``"solution": true``.

Which practicals are listed at all, and which of them list a corrigé, is read
from the sources' own headers (see :mod:`jupytext_notebook_helper.selection`):
a practical whose header says ``publish: no`` has no entry here, and one
saying ``solution: no`` has no corrigé among its files.

The display name is the ``practical_name`` key of the source's percent-format
header, and ``practical_description`` a one-line summary the reader may show
next to it::

    # ---
    # jupyter:
    #   metadata:
    #     practical_name: Affinage LoRA d'un décodeur
    #     practical_description: Adapter un décodeur sur un corpus d'instructions
    # ---

The name falls back to the file name, title-cased; a source without a
description simply has no ``description`` key.

A practical may come with a paper exercise sheet (a TD), written in Typst
next to the sources: ``<exercises-dir>/<name>.typ`` (``--exercises-dir``).
When it exists, its PDF is listed among the practical's files (``"exercises":
true``), and its corrected version too when the corrigé of the practical is
released (``"exercises": true, "solution": true``).

This reads the headers only: no notebook is built, so it is cheap enough to run
before every build of the consumer (`make manifest`).
"""

from __future__ import annotations

import argparse
import json
import posixpath
import re
import sys
from pathlib import Path
from typing import Any

from jupytext_notebook_helper import selection
from jupytext_notebook_helper.header import (  # noqa: F401  (part of this module's API)
    display_name,
    metadata_value,
    read_header,
)

# A `host:` prefix on a deployment path (rsync's own syntax). A Windows drive
# letter is not a concern here: these are remote paths.
_HOST_PREFIX = re.compile(r"^(?P<host>[^/:]+):(?P<path>/.*)$")


def base_url(
    *, given: str | None, deploy_path: str | None, relative_to: str | None
) -> str:
    """Where the notebooks are served from, as seen by the consumer.

    ``given`` wins. Otherwise the two deployment paths are compared: where
    ``make rsync`` puts the notebooks, and where the consumer puts itself. Both
    may carry an rsync ``host:`` prefix; a different host on each side has no
    relative URL, and says so rather than emitting a wrong one.
    """
    if given:
        return given if given.endswith("/") else given + "/"
    if not deploy_path or not relative_to:
        return ""

    hosts = []
    paths = []
    for value in (deploy_path, relative_to):
        match = _HOST_PREFIX.match(value)
        hosts.append(match.group("host") if match else None)
        paths.append(match.group("path") if match else value)
    if hosts[0] and hosts[1] and hosts[0] != hosts[1]:
        raise SystemExit(
            f"manifest: the practicals go to {hosts[0]} and their reader to "
            f"{hosts[1]} — no relative URL joins the two; set --base-url"
        )

    relative = posixpath.relpath(paths[0], paths[1])
    return "" if relative == "." else relative.rstrip("/") + "/"


# The two spellings of a GitHub remote, SSH and HTTPS, with an optional `.git`.
_GITHUB_REMOTE = re.compile(
    r"^(?:git@github\.com:|(?:ssh://)?git@github\.com/|https?://(?:[^@/]+@)?github\.com/)"
    r"(?P<owner>[^/]+)/(?P<repo>.+?)(?:\.git)?/?$"
)


def github_colab_prefix(git_url: str, branch: str) -> str | None:
    """Where Colab opens the notebooks of that repository from, or ``None``.

    Colab has no way of importing an arbitrary URL: it reads a notebook from
    GitHub, from Drive or from a gist. So a repository that is not on GitHub
    has no such prefix, and says so by returning ``None`` rather than a link
    that would fail in the browser and nowhere else.
    """
    match = _GITHUB_REMOTE.match(git_url.strip())
    if not match:
        return None
    owner, repo = match.group("owner"), match.group("repo")
    return f"https://colab.research.google.com/github/{owner}/{repo}/blob/{branch}/"


def parse_bundle(value: str) -> dict[str, str]:
    """``id=path`` (as given on the command line) as a manifest entry."""
    bundle_id, sep, path = value.partition("=")
    if not sep or not bundle_id.strip() or not path.strip():
        raise SystemExit(f"manifest: --bundle expects id=path, got {value!r}")
    return {"id": bundle_id.strip(), "path": path.strip()}


def colab_entry(label: str, path: str, url_prefix: str | None) -> dict[str, Any]:
    """A Colab file entry: its path, and the absolute URL when there is one."""
    entry: dict[str, Any] = {"label": label, "path": path}
    if url_prefix:
        entry["url"] = url_prefix + path
    return entry


def exercise_entries(
    stem: str,
    *,
    exercises_dir: Path | None,
    subdir: str,
    label: str,
    solution_label: str,
    solution_subdir: str | None,
) -> list[dict[str, Any]]:
    """The exercise-sheet files of a practical: none without a ``<stem>.typ``."""
    if exercises_dir is None or not (exercises_dir / f"{stem}.typ").is_file():
        return []
    entries: list[dict[str, Any]] = [
        {"label": label, "path": f"{subdir}/{stem}.pdf", "exercises": True}
    ]
    if solution_subdir:
        entries.append(
            {
                "label": solution_label,
                "path": f"{solution_subdir}/{subdir}/{stem}.pdf",
                "exercises": True,
                "solution": True,
            }
        )
    return entries


def build(
    *,
    sources_dir: Path,
    local_subdir: str,
    colab_subdir: str,
    local_label: str,
    colab_label: str,
    name_key: str,
    url: str,
    description_key: str | None = None,
    bundles: list[dict[str, str]] | None = None,
    solution_subdir: str | None = None,
    solution_label: str = "Solution",
    solution_colab_label: str = "Solution (Colab)",
    solutions_default: bool = True,
    solutions: str | list[str] | None = None,
    colab_url_prefix: str | None = None,
    order: str | list[str] | None = None,
    exclude: str | list[str] | None = None,
    exercises_dir: Path | None = None,
    exercises_subdir: str = "exercises",
    exercises_label: str = "Exercises (PDF)",
    exercises_solution_label: str = "Exercises — solution (PDF)",
) -> dict[str, Any]:
    # Each source's own header says whether it is handed out, and whether its
    # corrigé goes with it (see :mod:`jupytext_notebook_helper.selection`). A
    # practical held back is absent from the manifest altogether: what is not
    # announced is exactly what `rsync` does not deploy.
    # `exclude`: held back by the build itself (tp.mk's DEV, outside the
    # development build), whatever the headers say.
    excluded = set(exclude.split() if isinstance(exclude, str) else exclude or ())
    # `solutions`: the corrigés the course releases (tp.mk's SOLUTIONS).
    released = selection.parse_order(solutions)
    practicals = []
    for source in selection.sources(sources_dir, order):
        if not selection.is_published(source) or source.stem in excluded:
            continue
        stem = source.stem
        files: list[dict[str, Any]] = [
            {"label": local_label, "path": f"{local_subdir}/{stem}.ipynb"}
        ]
        if colab_subdir:
            files.append(
                colab_entry(
                    colab_label, f"{colab_subdir}/{stem}.ipynb", colab_url_prefix
                )
            )
        if solution_subdir and selection.has_solution(
            source, default=solutions_default, released=released
        ):
            files.append(
                {
                    "label": solution_label,
                    "path": f"{solution_subdir}/{local_subdir}/{stem}.ipynb",
                    "solution": True,
                }
            )
            if colab_subdir:
                entry = colab_entry(
                    solution_colab_label,
                    f"{solution_subdir}/{colab_subdir}/{stem}.ipynb",
                    colab_url_prefix,
                )
                entry["solution"] = True
                files.append(entry)
        # The sheet goes with the notebook it prepares, its corrigé with the
        # other solutions.
        sheets = exercise_entries(
            stem,
            exercises_dir=exercises_dir,
            subdir=exercises_subdir,
            label=exercises_label,
            solution_label=exercises_solution_label,
            solution_subdir=solution_subdir
            if solution_subdir
            and selection.has_solution(
                source, default=solutions_default, released=released
            )
            else None,
        )
        first_solution = next(
            (i for i, f in enumerate(files) if f.get("solution")), len(files)
        )
        files[first_solution:first_solution] = [
            s for s in sheets if not s.get("solution")
        ]
        files.extend(s for s in sheets if s.get("solution"))
        entry: dict[str, Any] = {
            "id": stem,
            "name": display_name(source, name_key),
        }
        description = (
            metadata_value(source, description_key) if description_key else None
        )
        if description:
            entry["description"] = description
        entry["files"] = files
        practicals.append(entry)
    manifest: dict[str, Any] = {"version": 1, "baseUrl": url}
    if bundles:
        manifest["bundles"] = bundles
    manifest["practicals"] = practicals
    return manifest


def write_text_if_changed(output: Path, text: str) -> bool:
    """Write a generated file, and say whether it actually changed.

    What reads these files keys off their timestamp — the consumer's build for
    the manifest, rsync for the index page — so rewriting identical bytes
    would rebuild or re-upload them for nothing on every run.
    """
    if output.exists() and output.read_text(encoding="utf-8") == text:
        return False
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(text, encoding="utf-8")
    return True


def write_if_changed(output: Path, manifest: dict[str, Any]) -> bool:
    """Write the manifest, and say whether it actually changed."""
    return write_text_if_changed(
        output, json.dumps(manifest, indent=2, ensure_ascii=False) + "\n"
    )


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        prog="python -m jupytext_notebook_helper.manifest",
        description="Write a JSON description of the practicals",
    )
    parser.add_argument("--sources", type=Path, default=Path("sources"))
    parser.add_argument(
        "--order",
        default="",
        help="the course order, as source names separated by blanks "
        "(default: file name order)",
    )
    parser.add_argument(
        "--exclude",
        default="",
        help="source names held back (blank-separated): left out like a "
        "`publish: no` header",
    )
    parser.add_argument(
        "--local-subdir",
        default="local",
        help="sub-directory of the local variants",
    )
    parser.add_argument(
        "--colab-subdir",
        default="colab",
        help="sub-directory of the Colab variants; empty to leave them out",
    )
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--local-label", default="Notebook")
    parser.add_argument("--colab-label", default="Colab")
    parser.add_argument(
        "--bundle",
        action="append",
        default=[],
        metavar="ID=PATH",
        help="a course-wide archive, relative to the base URL (repeatable)",
    )
    parser.add_argument(
        "--solution-subdir",
        help="sub-directory of the solution notebooks, relative to the base URL; "
        "unset leaves them out",
    )
    parser.add_argument("--solution-label", default="Solution")
    parser.add_argument("--solution-colab-label", default="Solution (Colab)")
    parser.add_argument(
        "--solutions-default",
        choices=("yes", "no"),
        default="yes",
        help="whether a source whose header says nothing about its corrigé "
        "releases it (the course's PUBLISH_SOLUTIONS); a header always wins",
    )
    parser.add_argument(
        "--solutions",
        default="",
        help="the practicals whose corrigé the course releases, as source names "
        "separated by blanks (the course's SOLUTIONS); a header always wins",
    )
    parser.add_argument(
        "--exercises-dir",
        type=Path,
        help="directory of the Typst exercise sheets (<name>.typ); a practical "
        "with one gets its PDF listed among its files",
    )
    parser.add_argument(
        "--exercises-subdir",
        default="exercises",
        help="sub-directory the exercise PDFs are served from (default: exercises)",
    )
    parser.add_argument("--exercises-label", default="Exercises (PDF)")
    parser.add_argument(
        "--exercises-solution-label", default="Exercises — solution (PDF)"
    )
    parser.add_argument(
        "--name-key",
        default="practical_name",
        help="header key holding the display name (under jupyter.metadata)",
    )
    parser.add_argument(
        "--description-key",
        default="practical_description",
        help="header key holding a one-line description (under jupyter.metadata); "
        "sources that have it get a `description` in their entry",
    )
    parser.add_argument(
        "--colab-git-url",
        help="the public git repository the Colab notebooks are published to "
        "(`make publish-git`); when it is on GitHub, the Colab entries get an "
        "absolute URL opening them in Colab",
    )
    parser.add_argument(
        "--colab-git-branch",
        default="main",
        help="the branch published there (default: main)",
    )
    parser.add_argument(
        "--base-url", help="where the notebooks are served from, for the consumer"
    )
    parser.add_argument(
        "--deploy-path", help="where `make rsync` puts the notebooks (host:/path)"
    )
    parser.add_argument(
        "--relative-to", help="where the consumer puts itself (host:/path)"
    )
    args = parser.parse_args(argv)

    if not args.sources.is_dir():
        raise SystemExit(f"manifest: no sources directory at {args.sources}")

    colab_url_prefix = None
    if args.colab_git_url:
        colab_url_prefix = github_colab_prefix(
            args.colab_git_url, args.colab_git_branch
        )
        if colab_url_prefix is None:
            print(
                f"manifest: {args.colab_git_url} is not on GitHub — Colab opens a "
                "notebook from GitHub, Drive or a gist only, so the Colab entries "
                "stay relative to the base URL",
                file=sys.stderr,
            )

    manifest = build(
        sources_dir=args.sources,
        order=args.order,
        exclude=args.exclude,
        local_subdir=args.local_subdir.strip("/"),
        colab_subdir=args.colab_subdir,
        local_label=args.local_label,
        colab_label=args.colab_label,
        name_key=args.name_key,
        description_key=args.description_key,
        bundles=[parse_bundle(value) for value in args.bundle],
        solution_subdir=args.solution_subdir.strip("/")
        if args.solution_subdir
        else None,
        solution_label=args.solution_label,
        solution_colab_label=args.solution_colab_label,
        solutions_default=args.solutions_default == "yes",
        solutions=args.solutions,
        colab_url_prefix=colab_url_prefix,
        exercises_dir=args.exercises_dir,
        exercises_subdir=args.exercises_subdir.strip("/"),
        exercises_label=args.exercises_label,
        exercises_solution_label=args.exercises_solution_label,
        url=base_url(
            given=args.base_url,
            deploy_path=args.deploy_path,
            relative_to=args.relative_to,
        ),
    )
    changed = write_if_changed(args.output, manifest)
    count = len(manifest["practicals"])
    state = "written" if changed else "unchanged"
    print(f"{args.output}: {count} practicals, {state}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
