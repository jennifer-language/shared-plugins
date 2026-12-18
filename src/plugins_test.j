# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.30.0

/**
 * White-box tests for `plugins.j`, run by `jennifer test src/plugins_test.j`:
 * the lists name every module of `src/` exactly once.
 * @module plugins_test
 * @author mplx <mplx@jennifer-lang.dev>
 * @license LGPL-3.0-only
 */
use testing;
use fs;
use path;
use os;
use strings;
use lists;

func modules() as list of string {
    def out as list of string;
    for (def name in fs.list(path.join(os.cwd(), "src"))) {
        if (strings.endsWith($name, ".j") and not strings.endsWith($name, "_test.j")) {
            $out[] = $name[..len($name) - 2];
        }
    }
    return $out;
}

func testEveryModuleIsListedOnce() {
    testing.assertEqual(lists.sort(lists.concat(PREPROCESSORS, SUPPORT)), lists.sort(modules()));
}

func testThePreprocessorsAreSorted() {
    testing.assertEqual(lists.sort(PREPROCESSORS), PREPROCESSORS);
}

func testEachPreprocessorAnswersBothWays() {
    for (def name in PREPROCESSORS) {
        def source as string init fs.readString(path.join(os.cwd(), "src", $name + ".j"));
        testing.assertContains($source, 'export func reply(request as string) as string {');
        testing.assertContains($source, 'export func run(request as string) as int {');
    }
}
