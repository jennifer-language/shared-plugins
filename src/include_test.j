# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <jennifer@mplx.dev>
# pragma-jennifer-version: >=0.31.0

/**
 * White-box tests for `include.j`, run by `jennifer test src/include_test.j`.
 *
 * The plugin reads files a chapter names, so the tests that matter are the ones
 * about **which** files: a path that climbs out of the book is refused, a
 * missing one stops the build, and a range past the end of a file is an error
 * rather than an empty page. The rest is the line arithmetic, which is 1-based
 * the way an editor is and inclusive at both ends.
 * @module include_test
 * @author mplx <jennifer@mplx.dev>
 * @license LGPL-3.0-only
 */
use testing;
use os;

# A book with a file worth quoting, and a file outside it worth not quoting.
func bookTree() {
    def root as string init fs.makeTempDir(os.tempDir(), "include-");
    fs.mkdirAll(path.join($root, "book/examples"));
    fs.writeString(path.join($root, "book/examples/hello.j"), "one\ntwo\nthree\nfour\nfive\n");
    fs.writeString(path.join($root, "secret.txt"), "not part of the book\n");
    return $root;
}

func requestFor(root as string, content as string) {
    return '{"api":1,"kind":"preprocessor","book":{"title":"A Book","description":"d",' +
        '"authors":["Ada"],"language":"en","src":' + json.encode(path.join($root, "book")) +
        ',"out":"site"},' +
        '"plugin":{"name":"include","settings":{}},' +
        '"entries":[],"chapters":[{"src":"index.md","content":' +
        json.encode($content) + '}]}';
}

func testTheWholeFileIsTheDefault() {
    testing.assertEqual(slice("f", "one\ntwo\nthree\n", 0, 0), "one\ntwo\nthree");
}

# 1-based and inclusive at both ends, the way an editor counts and a reader
# reading `:3:12` expects.
func testARangeCountsFromOneAndIncludesBothEnds() {
    def text as string init "one\ntwo\nthree\nfour\nfive\n";
    testing.assertEqual(slice("f", $text, 2, 4), "two\nthree\nfour");
    testing.assertEqual(slice("f", $text, 3, 3), "three");
    testing.assertEqual(slice("f", $text, 1, 1), "one");
}

func testAnOpenRangeRunsToTheEnd() {
    def text as string init "one\ntwo\nthree\n";
    testing.assertEqual(slice("f", $text, 2, 0), "two\nthree");
}

func aLastLinePastTheEnd() {
    slice("f", "one\ntwo\nthree\n", 2, 99);
}

func aRangeThatEndsFirst() {
    slice("f", "one\ntwo\nthree\n", 3, 2);
}

# A range that names no lines of the file is refused rather than shortened: the
# book meant to quote those lines.
func testARangeOutsideTheFileIsRefused() {
    testing.assertThrows("aLastLinePastTheEnd", "plugin");
    testing.assertThrows("aRangeThatEndsFirst", "plugin");
}

# The trailing newline every text file ends with splits into an empty line that
# is not a line of the file.
func testTheTrailingNewlineIsNotALine() {
    testing.assertEqual(slice("f", "one\n", 0, 0), "one");
    testing.assertEqual(slice("f", "one\n", 1, 1), "one");
}

func aFirstLinePastTheEnd() {
    slice("examples/hello.j", "one\ntwo\n", 9, 0);
}

# The book meant to quote something, so an empty page is the wrong answer.
func testAFirstLinePastTheEndIsRefused() {
    testing.assertThrows("aFirstLinePastTheEnd", "plugin");
}

func testAPathInsideTheBookResolves() {
    def root as string init bookTree();
    def book as string init path.join($root, "book");
    testing.assertEqual(resolve($book, "examples/hello.j"), path.join($book, "examples/hello.j"));
    fs.removeAll($root);
}

# A book is a directory. A preprocessor that reads `/etc/passwd` into a page
# because a chapter says so is a hole rather than a feature.
func aPathThatClimbsOut() {
    def root as string init bookTree();
    try {
        resolve(path.join($root, "book"), "../secret.txt");
    } catch (e) {
        fs.removeAll($root);
        throw $e;
    }
}

func testAPathThatClimbsOutOfTheBookIsRefused() {
    testing.assertThrows("aPathThatClimbsOut", "plugin");
}

func aPathToNothing() {
    def root as string init bookTree();
    try {
        resolve(path.join($root, "book"), "examples/missing.j");
    } catch (e) {
        fs.removeAll($root);
        throw $e;
    }
}

func testAPathToNothingIsRefused() {
    testing.assertThrows("aPathToNothing", "plugin");
}

func testADirectiveIsReplacedByTheFile() {
    def root as string init bookTree();
    def out as string init expand(
        path.join($root, "book"),
        "index.md",
        "Before\n\n" + '{{#include examples/hello.j}}' + "\n\nAfter\n",
        MAX_BYTES);
    testing.assertContains($out, "Before\n\none\ntwo\nthree\nfour\nfive\n\nAfter");
    fs.removeAll($root);
}

func testADirectiveMayNameARange() {
    def root as string init bookTree();
    def book as string init path.join($root, "book");
    testing.assertContains(
        expand($book, "index.md", '{{#include examples/hello.j:2:3}}' + "\n", MAX_BYTES),
        "two\nthree");
    testing.assertContains(
        expand($book, "index.md", '{{#include examples/hello.j:4}}' + "\n", MAX_BYTES),
        "four\nfive");
    fs.removeAll($root);
}

# The directive has to stand alone on its line: one inside a sentence is prose
# about the syntax, which the manual documenting this plugin is full of.
func testADirectiveInASentenceIsProse() {
    def root as string init bookTree();
    def content as string init 'Write {{#include examples/hello.j}} to pull a file in.' + "\n";
    testing.assertEqual(
        expand(path.join($root, "book"), "index.md", $content, MAX_BYTES),
        $content);
    fs.removeAll($root);
}

# A backslash prints the directive instead of following it, which is how a book
# shows the syntax. The convention is mdBook's.
func testABackslashPrintsTheDirective() {
    def root as string init bookTree();
    def out as string init expand(
        path.join($root, "book"),
        "index.md",
        '\{{#include examples/hello.j}}' + "\n",
        MAX_BYTES);
    testing.assertEqual($out, '{{#include examples/hello.j}}' + "\n");
    fs.removeAll($root);
}

# Once, not recursively: a file that includes a file that includes a file is a
# knot to untangle at three in the morning.
func testAnIncludedFilesOwnDirectivesAreLeftAlone() {
    def root as string init bookTree();
    def book as string init path.join($root, "book");
    fs.writeString(path.join($book, "examples/nested.j"), '{{#include examples/hello.j}}' + "\n");
    def out as string init expand(
        $book,
        "index.md",
        '{{#include examples/nested.j}}' + "\n",
        MAX_BYTES);
    testing.assertContains($out, '{{#include examples/hello.j}}');
    testing.assertFalse(strings.contains($out, "three"));
    fs.removeAll($root);
}

func testTheReplyCarriesOnlyWhatChanged() {
    def root as string init bookTree();
    def out as string init replyFor(json.decode(requestFor(
        $root,
        '{{#include examples/hello.j}}' + "\n")));
    testing.assertEqual(json.length(json.decode($out), "/chapters"), 1);
    def quiet as string init replyFor(json.decode(requestFor($root, "Nothing to pull in.\n")));
    testing.assertEqual(json.length(json.decode($quiet), "/chapters"), 0);
    fs.removeAll($root);
}

func testRunExpandsTheBook() {
    def root as string init bookTree();
    testing.assertEqual(run(requestFor($root, '{{#include examples/hello.j}}' + "\n")), 0);
    fs.removeAll($root);
}

# A directive naming something it may not read stops the build, with the message
# on stderr and a status the build can see.
func testRunReportsARefusedDirective() {
    def root as string init bookTree();
    testing.assertEqual(run(requestFor($root, '{{#include ../secret.txt}}' + "\n")), 1);
    fs.removeAll($root);
}

func testRunRefusesARequestItCannotAnswer() {
    def root as string init bookTree();
    def req as string init requestFor($root, "plain\n");
    testing.assertEqual(run(strings.replace($req, '"api":1', '"api":2')), 1);
    testing.assertEqual(run(strings.replace($req, '"preprocessor"', '"renderer"')), 1);
    testing.assertEqual(run(""), 1);
    fs.removeAll($root);
}

# What `expand` refused, at its place, or "" when it took the chapter.
func refusalIn(book as string, content as string) {
    try {
        expand($book, "guide.md", $content, MAX_BYTES);
    } catch (e) {
        testing.assertEqual($e.kind, "plugin");
        return $e.message;
    }
    return "";
}

# Each of these was left as text, quoted short, or quoted empty; each is now an
# error at the chapter and line that wrote it.
func testAMalformedDirectiveOrRangeIsRefusedAtItsLine() {
    def root as string init bookTree();
    def book as string init path.join($root, "book");
    testing.assertContains(
        refusalIn($book, "x\n" + '{{#include examples/hello.j:5:2}}' + "\n"),
        "guide.md:2: examples/hello.j: the range 5:2 ends before it starts");
    testing.assertContains(
        refusalIn($book, '{{#include examples/hello.j:0:2}}' + "\n"),
        "guide.md:1: lines count from 1");
    testing.assertContains(
        refusalIn($book, '{{#include examples/hello.j:2:9}}' + "\n"),
        "line 9 is past the end of the file (5 lines)");
    testing.assertContains(refusalIn($book, '{{#include}}' + "\n"), "not a directive");
    testing.assertContains(
        refusalIn($book, '{{#include examples/hello.j:x}}' + "\n"),
        "not a directive");
    testing.assertContains(
        refusalIn($book, '{{#include examples/hello.j:1:2:3}}' + "\n"),
        "not a directive");
    testing.assertContains(
        refusalIn($book, '{{#include examples/hello.j}} and more' + "\n"),
        "not a directive");
    fs.removeAll($root);
}

# The check is on real paths: a link inside the book that points out of it
# leads out of it.
func testASymbolicLinkOutOfTheBookIsRefused() {
    def root as string init bookTree();
    def book as string init path.join($root, "book");
    os.run(["ln", "-s", path.join($root, "secret.txt"), path.join($book, "examples/leak.txt")]);
    testing.assertContains(
        refusalIn($book, '{{#include examples/leak.txt}}' + "\n"),
        "examples/leak.txt: outside the book");
    os.run(["ln", "-s", $root, path.join($book, "up")]);
    testing.assertContains(
        refusalIn($book, '{{#include up/secret.txt}}' + "\n"),
        "outside the book");
    fs.removeAll($root);
}

# A book whose source is the directory the build runs in, `src = "."`.
func testABookRootedAtTheWorkingDirectoryResolves() {
    testing.assertEqual(resolve(".", "src/include.j"), "src/include.j");
    testing.assertEqual(resolve("./", "./src/include.j"), "src/include.j");
}

# What `expand` threw under a cap, as "kind message".
func thrownUnder(book as string, content as string, maxBytes as int) {
    try {
        expand($book, "guide.md", $content, $maxBytes);
    } catch (e) {
        return $e.kind + " " + $e.message;
    }
    return "";
}

# hello.j is 24 bytes, 23 of them put in the chapter.
func testTheSizeCaps() {
    def root as string init bookTree();
    def book as string init path.join($root, "book");
    def line as string init '{{#include examples/hello.j}}' + "\n";
    testing.assertEqual(thrownUnder($book, $line, 24), "");
    testing.assertContains(
        thrownUnder($book, "x\n" + $line, 23),
        "limit guide.md:2: examples/hello.j: 24 bytes, over the 23");
    testing.assertEqual(thrownUnder($book, strings.replicate($line, 4), 24), "");
    testing.assertContains(
        thrownUnder($book, strings.replicate($line, 5), 24),
        "limit guide.md:5: the chapter includes over 96 bytes");
    fs.removeAll($root);
}

func repliesWith(root as string, settings as string) {
    replyFor(json.decode(strings.replace(
        requestFor($root, '{{#include examples/hello.j}}' + "\n"),
        '"settings":{}',
        '"settings":' + $settings)));
}

func testTheCapIsASetting() {
    def root as string init bookTree();
    repliesWith($root, '{"maxBytes":0}');
    def kinds as list of string;
    for (def settings in ['{"maxBytes":10}', '{"maxBytes":-1}', '{"maxbytes":10}']) {
        try {
            repliesWith($root, $settings);
        } catch (e) {
            $kinds[] = $e.kind;
        }
    }
    testing.assertEqual($kinds, ["limit", "plugin", "plugin"]);
    fs.removeAll($root);
}

# A range too long to be a line number is malformed, and a file that is not
# text is refused where the directive stands.
func testWhatAFileCannotGiveIsRefusedAtItsLine() {
    def root as string init bookTree();
    def book as string init path.join($root, "book");
    testing.assertContains(
        thrownUnder($book, '{{#include examples/hello.j:99999999999999999999}}', 99),
        "plugin guide.md:1: not a directive");
    fs.writeBytes(path.join($book, "bad.bin"), encoding.fromText("hex", "61fffe"));
    testing.assertContains(thrownUnder($book, "x\n" + '{{#include bad.bin}}', 99), "guide.md:2: ");
    fs.removeAll($root);
}

func testTheDirectivesIndentationIsKept() {
    def root as string init bookTree();
    def book as string init path.join($root, "book");
    fs.writeString(path.join($book, "gap.txt"), "one\n\ntwo\n");
    testing.assertEqual(
        expand($book, "index.md", "- item\n\n  " + '{{#include gap.txt}}' + "\n", MAX_BYTES),
        "- item\n\n  one\n\n  two\n");
    fs.removeAll($root);
}
