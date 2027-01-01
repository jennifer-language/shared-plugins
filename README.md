# shared-plugins

The plugin kit and the preprocessors of Jennifer's own apps, written once. A
plugin speaks [Grimoire's plugin contract](https://grimoire.jennifer-lang.dev/docs/plugins.html),
api 1, which [Cantrip](https://cantrip.jennifer-lang.dev/) speaks too; this deck
holds the plugin's side of it and the preprocessors both apps ship.

## What it is

A deck named `@jennifer/plugins` that the apps and the plugins in their own
repositories vendor with `jvc`. It is **not published** to the registry: a
consumer takes it straight from this repository.

```toml
[decks]
"@jennifer/plugins" = "^0.2.0"

[sources]
"@jennifer/plugins" = "https://git.jennifer-lang.dev/jennifer-language/shared-plugins.git"
```

```jennifer
import "@jennifer/plugins/pluginkit.j" as kit;

export func reply(request as string) as string {
    def req as json.Value init kit.request($request, "preprocessor");
    # ... rewrite the chapters ...
    return kit.preprocessorReply([]);
}
```

It needs Jennifer 0.31.0 or newer. It declares `exec` for the three modules
that start a program (`lastmod.j` runs git, `katex.j` katex, `mermaid.j` a
Mermaid renderer); everything else loads on `jennifer-tiny`.

## Modules

| Module | What it is |
| - | - |
| `plugins.j` | the entry module: `PREPROCESSORS`, the names below, and `SUPPORT`, the modules that are not |
| `pluginkit.j` | the contract: reading and checking a request, the features, replies, settings, errors with a `chapter:line`, what each line of a chapter is (`blocksIn`), its fences and code spans, links into `_generated`, content-hash names, running a program, and `run`, the launcher's stdin-to-stdout loop |
| `pluginwork.j` | bounded concurrent work: `work(jobs, worker, context, items)` |
| `include.j` | preprocessor: pulls a file, or a range of its lines, into a chapter |
| `macros.j` | preprocessor: replaces `{{ version }}` and the other values the book sets |
| `emoji.j` | preprocessor: turns `:rocket:` into the character |
| `figure.j` | preprocessor: writes a picture's caption under it |
| `glossary.j` | preprocessor: links a term's first use to its definition |
| `apiref.j` | preprocessor: writes reference chapters from Jennifer docblocks |
| `lastmod.j` | preprocessor: adds a `Last updated` line from git (`exec`) |
| `katex.j` | preprocessor: typesets `` $`...`$ `` and a `math` fence as MathML with `katex` (`exec`) |
| `mermaid.j` | preprocessor: draws a `mermaid` fence as an SVG and a PNG with `merman-cli` or `mmdr` (`exec`) |

The kit and `pluginwork.j` import nothing but the standard library. The tests of
`katex.j` and `mermaid.j` drive the stand-ins in `tests/` (`fake-katex`,
`fake-renderer`) instead of the real programs; Grimoire's
`scripts/check-katex.sh` and `scripts/check-mermaid.sh` build an example book
with the real ones. A
preprocessor imports the kit as `./pluginkit.j`, so a consumer's vendored copy
is one tree. Each is a module that exports `reply(request as string) as string`
and `run(request as string) as int`; the launchers that run one as a program
(`grimoire-NAME`) stay in the apps, since a deck's `src/` holds modules only.

Grimoire's renderers (sitemap, EPUB, feed, link check, redirects) are not here:
they are about books, and Cantrip refuses them.

## Development

```sh
tools/check.sh                        # the gate CI runs: fmt, lint, docblocks, version pragmas, tests
jennifer test src/emoji_test.j        # one suite
```

A change to the contract is a change to Grimoire and Cantrip too: bump this
deck's version, tag it, then update `camcorder.lock` in each consumer
(`jvc update @jennifer/plugins`).

## Licence

LGPL-3.0-only. Copyright (C) 2026 mplx.
