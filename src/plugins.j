# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.30.0

/**
 * The entry module of the `@jennifer/plugins` deck: what it holds.
 *
 * A host imports the modules it needs by name (`@jennifer/plugins/pluginkit.j`,
 * or loads `@jennifer/plugins/NAME.j` with the `plugin` library); this module
 * only lists them, and imports none, so importing it loads no preprocessor and
 * needs no capability.
 * @module plugins
 * @author mplx <mplx@jennifer-lang.dev>
 * @license LGPL-3.0-only
 */

/**
 * The preprocessors of the deck, sorted: each is `NAME.j`, exporting
 * `reply(request as string) as string` for a host that loads it in-process and
 * `run(request as string) as int` for its launcher, `grimoire-NAME`.
 */
export def const PREPROCESSORS as list of string init [
    "apiref",
    "emoji",
    "figure",
    "glossary",
    "include",
    "katex",
    "lastmod",
    "macros",
    "mermaid"
];

/** The modules that are not preprocessors: the plugin kit, and this one. */
export def const SUPPORT as list of string init ["pluginkit", "pluginwork", "plugins"];
