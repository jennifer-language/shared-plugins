# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <jennifer@mplx.dev>
# pragma-jennifer-version: >=0.31.0

/**
 * White-box tests for `pluginkit.j`, run by `jennifer test src/pluginkit_test.j`.
 *
 * The fence scanner gets the most cases, because every plugin that leaves code
 * alone leans on it and a wrong answer rewrites an example a page meant to
 * show. The cases follow the CommonMark spec's section on fenced code blocks.
 * @module pluginkit_test
 * @author mplx <jennifer@mplx.dev>
 * @license LGPL-3.0-only
 */
use testing;
use task;
use time;

# --- fences: openers --------------------------------------------------

func testBackticksAndTildesOpenAFence() {
    testing.assertEqual(openerOf("```").size, 3);
    testing.assertEqual(openerOf("```").mark, "`");
    testing.assertEqual(openerOf("~~~~~").size, 5);
    testing.assertEqual(openerOf("~~~~~").mark, "~");
    testing.assertEqual(openerOf("``").size, 0);
    testing.assertEqual(openerOf("~~").size, 0);
    testing.assertEqual(openerOf("text").size, 0);
    testing.assertEqual(openerOf("").size, 0);
}

# Up to three columns of indentation; four is indented code.
func testAnOpenerMayBeIndentedThreeColumns() {
    testing.assertEqual(openerOf("   ```").width, 3);
    testing.assertEqual(openerOf("   ```").indent, "   ");
    testing.assertEqual(openerOf("    ```").size, 0);
    testing.assertEqual(openerOf("\t```").size, 0);
    # A tab after a space still reaches column four.
    testing.assertEqual(openerOf(" \t```").size, 0);
}

func testTheInfoStringIsTrimmed() {
    testing.assertEqual(openerOf("```  mermaid title  ").info, "mermaid title");
    testing.assertEqual(languageOf("mermaid title"), "mermaid");
    testing.assertEqual(languageOf("  rust\tlinenos"), "rust");
    testing.assertEqual(languageOf(""), "");
}

# After backticks the info string may not hold a backtick: such a line is an
# inline code span. After tildes it may.
func testABacktickInABacktickInfoStringIsNoFence() {
    testing.assertEqual(openerOf("``` aa `").size, 0);
    testing.assertEqual(openerOf("~~~ aa ` ~~~").size, 3);
    testing.assertEqual(openerOf("~~~ aa ` ~~~").info, "aa ` ~~~");
}

# --- fences: closers --------------------------------------------------

func testACloserIsAtLeastAsLongAndTheSameCharacter() {
    def open as Fence init openerOf("````");
    testing.assertTrue(closes("````", $open));
    testing.assertTrue(closes("``````", $open));
    testing.assertFalse(closes("```", $open));
    testing.assertFalse(closes("~~~~", $open));
}

# A closer takes no info string, and at most three columns of indentation.
func testACloserCarriesNothingButSpaces() {
    def open as Fence init openerOf("```");
    testing.assertTrue(closes("```   ", $open));
    testing.assertTrue(closes("   ```", $open));
    testing.assertFalse(closes("``` js", $open));
    testing.assertFalse(closes("    ```", $open));
    testing.assertFalse(closes("``` ```", $open));
}

# --- fences: blocks ---------------------------------------------------

func testAFenceIsFoundWithItsBody() {
    def found as list of Fence init fencesIn("text\n\n```sh\nls\npwd\n```\nafter\n");
    testing.assertEqual(len($found), 1);
    testing.assertEqual($found[0].first, 2);
    testing.assertEqual($found[0].last, 5);
    testing.assertTrue($found[0].closed);
    testing.assertEqual($found[0].info, "sh");
    testing.assertEqual($found[0].body, "ls\npwd\n");
}

# A shorter run, or the other character, is content.
func testAFenceInsideALongerOneIsContent() {
    def found as list of Fence init fencesIn("````md\n```js\nx\n```\n````\n\n~~~\n```\n~~~\n");
    testing.assertEqual(len($found), 2);
    testing.assertEqual($found[0].body, "```js\nx\n```\n");
    testing.assertEqual($found[1].body, "```\n");
}

# A fence that is never closed runs to the end of the chapter.
func testAnUnclosedFenceRunsToTheEnd() {
    def found as list of Fence init fencesIn("```\naaa\n\n```js\nbbb\n");
    testing.assertEqual(len($found), 1);
    testing.assertFalse($found[0].closed);
    testing.assertEqual($found[0].last, 5);
    testing.assertEqual($found[0].body, "aaa\n\n```js\nbbb\n\n");
}

# An indented fence takes up to its own indentation off each content line, and
# no more.
func testAnIndentedFenceTakesItsIndentationOff() {
    def found as list of Fence init fencesIn("  ```\n  aaa\naaa\n     aaa\n  ```\n");
    testing.assertEqual($found[0].body, "aaa\naaa\n   aaa\n");
    testing.assertEqual($found[0].indent, "  ");
}

func testAnEmptyFenceHasAnEmptyBody() {
    def found as list of Fence init fencesIn("```\n```\n");
    testing.assertEqual(len($found), 1);
    testing.assertEqual($found[0].body, "");
}

# Indented code is never a fence, so a fence written inside it is not found.
func testIndentedCodeIsNoFence() {
    testing.assertEqual(len(fencesIn("    ```\n    x\n    ```\n")), 0);
}

func testCrlfLinesAreRead() {
    def found as list of Fence init fencesIn("```mermaid\r\ngraph\r\n```\r\n");
    testing.assertEqual(len($found), 1);
    testing.assertTrue($found[0].closed);
    testing.assertEqual($found[0].info, "mermaid");
    testing.assertEqual($found[0].body, "graph\n");
}

func testSeveralFencesAreFoundInOrder() {
    def found as list of Fence init fencesIn("```a\n1\n```\n\ntext\n\n~~~b\n2\n~~~\n");
    testing.assertEqual(len($found), 2);
    testing.assertEqual($found[0].info, "a");
    testing.assertEqual($found[1].info, "b");
    testing.assertEqual($found[1].first, 6);
}

func testFencedLinesMarkTheFencesAndTheirContent() {
    def marks as list of bool init fencedLines("a\n```\nb\n```\nc");
    testing.assertEqual(len($marks), 5);
    testing.assertFalse($marks[0]);
    testing.assertTrue($marks[1]);
    testing.assertTrue($marks[2]);
    testing.assertTrue($marks[3]);
    testing.assertFalse($marks[4]);
    # Unclosed: everything after the opener.
    def open as list of bool init fencedLines("a\n~~~\nb");
    testing.assertFalse($open[0]);
    testing.assertTrue($open[2]);
}

# --- the contract -----------------------------------------------------

def const GOOD as string init '{"api":1,"kind":"preprocessor","book":{"src":"docs"},"chapters":[]}';

func emptyRequest() {
    request("  ", "preprocessor");
}

func emptyObject() {
    request('{}', "preprocessor");
}

func notAnObject() {
    request("[1, 2]", "preprocessor");
}

func notJson() {
    request("api=1", "preprocessor");
}

func apiAsText() {
    request(strings.replace(GOOD, '"api":1', '"api":"1"'), "preprocessor");
}

func noKind() {
    request(strings.replace(GOOD, '"kind":"preprocessor",', ""), "preprocessor");
}

func testAMalformedRequestIsThePluginsError() {
    testing.assertThrows("emptyObject", "plugin");
    testing.assertThrows("notAnObject", "plugin");
    testing.assertThrows("notJson", "plugin");
    testing.assertThrows("apiAsText", "plugin");
    testing.assertThrows("noKind", "plugin");
}

func otherApi() {
    request(strings.replace(GOOD, '"api":1', '"api":2'), "preprocessor");
}

func otherKind() {
    request(GOOD, "renderer");
}

func testARequestIsCheckedBeforeItIsUsed() {
    testing.assertEqual(json.asInt(request(GOOD, "preprocessor"), "/api"), 1);
    testing.assertThrows("emptyRequest", "plugin");
    testing.assertThrows("otherApi", "plugin");
    testing.assertThrows("otherKind", "plugin");
    try {
        otherKind();
    } catch (e) {
        testing.assertEqual($e.message, "this is a renderer; the request asks for a preprocessor");
    }
    try {
        otherApi();
    } catch (e) {
        testing.assertEqual($e.message, "this plugin speaks api 1, the request speaks 2");
    }
}

func testFeaturesAreReadFromTheRequest() {
    testing.assertFalse(hasFeature(json.decode(GOOD), "files"));
    testing.assertTrue(hasFeature(json.decode('{"features":["x","files"]}'), "files"));
    testing.assertFalse(hasFeature(json.decode('{"features":"files"}'), "files"));
}

func filesMissing() {
    requireFiles(json.decode(GOOD));
}

func testRequireFilesNamesTheGrimoireThatHasThem() {
    testing.assertThrows("filesMissing", "plugin");
    try {
        filesMissing();
    } catch (e) {
        testing.assertContains($e.message, "Grimoire 0.5.0");
    }
    def dir as string init fs.makeTempDir(os.tempDir(), "pluginkit-");
    def req as json.Value init json.decode(
        '{"features":["files"],"plugin":{"files":' + json.encode($dir) + '}}');
    testing.assertEqual(requireFiles($req), $dir);
    fs.removeAll($dir);
}

func mathmlMissing() {
    requireFeature(json.decode('{"features":["files"]}'), "mathml");
}

# Every feature names the Grimoire that first offered it, so a plugin built for
# MathML refuses an older Grimoire with the version to upgrade to.
func testRequireFeatureNamesTheGrimoireThatHasIt() {
    testing.assertEqual(features(), ["files", "mathml"]);
    requireFeature(json.decode('{"features":["files","mathml"]}'), "mathml");
    testing.assertThrows("mathmlMissing", "plugin");
    try {
        mathmlMissing();
    } catch (e) {
        testing.assertEqual(
            $e.message,
            "this plugin needs Grimoire 0.5.0 or later, whose requests offer the `mathml` " +
                "feature; this one does not");
    }
}

func testRepliesAreTheContractsShape() {
    testing.assertEqual(
        preprocessorReply([chapterReply("a.md", "x\n")]),
        '{"api":1,"chapters":[{"src":"a.md","content":"x\n"}]}');
    testing.assertEqual(preprocessorReply([]), '{"api":1,"chapters":[]}');
    testing.assertEqual(rendererReply(["a.xml"], []), '{"api":1,"written":["a.xml"]}');
    testing.assertEqual(rendererReply([], ["w"]), '{"api":1,"warnings":["w"]}');
    testing.assertEqual(rendererReply([], []), '{"api":1}');
}

# --- errors -----------------------------------------------------------

func testAPlaceGoesIntoTheMessageAndTheFields() {
    try {
        failAt("plugin", "guide/a.md", 12, "broken");
    } catch (e) {
        testing.assertEqual($e.kind, "plugin");
        testing.assertEqual($e.message, "guide/a.md:12: broken");
        testing.assertEqual($e.file, "guide/a.md");
        testing.assertEqual($e.line, 12);
    }
    try {
        limit("over 10 bytes");
    } catch (e) {
        testing.assertEqual($e.kind, "limit");
    }
}

# --- settings ---------------------------------------------------------

func withSettings(settings as string) {
    return json.decode('{"plugin":{"name":"p","settings":' + $settings + '}}');
}

func testTypedSettingsAndTheirFallbacks() {
    def req as json.Value init withSettings(
        '{"s":"x","b":true,"i":3,"f":1.5,"n":2,"l":["a","b"],"a/b":"slash"}');
    testing.assertEqual(settingText($req, "s", "d"), "x");
    testing.assertEqual(settingText($req, "missing", "d"), "d");
    testing.assertTrue(settingBool($req, "b", false));
    testing.assertEqual(settingInt($req, "i", 0), 3);
    testing.assertEqual(settingNumber($req, "f", 0.0), 1.5);
    testing.assertEqual(settingNumber($req, "n", 0.0), 2.0);
    testing.assertEqual(settingTexts($req, "l", []), ["a", "b"]);
    testing.assertEqual(settingText($req, "a/b", ""), "slash");
    testing.assertTrue(hasSetting($req, "i"));
    testing.assertFalse(hasSetting($req, "z"));
}

func wrongSettingType() {
    settingBool(withSettings('{"b":"yes"}'), "b", false);
}

func unknownSetting() {
    checkSettings(withSettings('{"them":"dark","command":"x","args":[]}'), ["theme"]);
}

func testABadSettingIsRefused() {
    testing.assertThrows("wrongSettingType", "plugin");
    try {
        wrongSettingType();
    } catch (e) {
        testing.assertEqual($e.message, "setting `b` must be true or false, not string");
    }
    testing.assertThrows("unknownSetting", "plugin");
    try {
        unknownSetting();
    } catch (e) {
        testing.assertEqual($e.message, "unknown setting `them`; the settings are theme");
    }
}

# Grimoire's own keys are always allowed, and never listed as the plugin's.
func testGrimoiresKeysAreItsOwn() {
    def req as json.Value init withSettings('{"command":"x","args":[],"theme":"d"}');
    checkSettings($req, ["theme"]);
    testing.assertEqual(settingKeys($req), ["theme"]);
    testing.assertEqual(reservedKeys(), ["command", "args"]);
    testing.assertEqual(len(settingKeys(json.decode('{"plugin":{}}'))), 0);
}

func testAPointerKeyEscapesItsSeparators() {
    testing.assertEqual(pointerKey("a/b~c"), "a~1b~0c");
}

# --- generated files and names ----------------------------------------

func testALinkIsRelativeToItsChapter() {
    testing.assertEqual(
        generatedLink("index.md", "mermaid", "ab.svg"),
        "_generated/mermaid/ab.svg");
    testing.assertEqual(
        generatedLink("a/b/c.md", "diagrams", "ab.svg"),
        "../../_generated/diagrams/ab.svg");
    testing.assertEqual(generatedName(), "_generated");
}

func testAContentNameFollowsItsParts() {
    def name as string init contentName(["a", "b"], 16);
    testing.assertEqual(len($name), 16);
    testing.assertEqual(contentName(["a", "b"], 16), $name);
    testing.assertNotEqual(contentName(["a", "c"], 16), $name);
    # The parts are joined by newlines, so their boundaries count.
    testing.assertNotEqual(contentName(["ab"], 16), contentName(["a", "b"], 16));
    testing.assertEqual(
        contentName(["abc"], 64),
        "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
}

func tooManyDigits() {
    contentName(["a"], 65);
}

func testAContentNameHasAtMost64Digits() {
    testing.assertThrows("tooManyDigits", "plugin");
}

# --- other programs ---------------------------------------------------

func testARunGivesItsFirstMessageLine() {
    def ok as Ran init runProgram(["sh", "-c", "cat"], "in\n");
    testing.assertTrue($ok.started);
    testing.assertEqual($ok.stdout, "in\n");
    testing.assertEqual($ok.message, "");
    def bad as Ran init runProgram(
        [
            "sh",
            "-c",
            "echo; echo '  first  ' >&2; echo second >&2; exit 3"
        ],
        "");
    testing.assertEqual($bad.exitCode, 3);
    testing.assertEqual($bad.message, "first");
    def quiet as Ran init runProgram(["sh", "-c", "exit 4"], "");
    testing.assertEqual($quiet.message, "exited 4");
    def missing as Ran init runProgram(["pluginkit-no-such-program"], "");
    testing.assertFalse($missing.started);
    testing.assertNotEqual($missing.message, "");
}

func testAMissingProgramSaysWhatToDo() {
    testing.assertEqual(
        missingProgram("merman-cli", "not found", "merman-cli", "program"),
        "cannot run merman-cli (not found); install merman-cli, or set `program` to where it is");
    testing.assertNotEqual(onPath("sh"), "");
    testing.assertEqual(onPath("pluginkit-no-such-program"), "");
}

# --- what the request has to hold ---------------------------------------

func refusalOf(text as string) {
    try {
        request($text, "preprocessor");
    } catch (e) {
        testing.assertEqual($e.kind, "plugin");
        return $e.message;
    }
    return "";
}

func testAPreprocessorsRequestIsCheckedThrough() {
    testing.assertEqual(
        refusalOf(strings.replace(GOOD, '{"src":"docs"}', '{}')),
        "the request's book.src must be a string, not missing");
    testing.assertEqual(
        refusalOf(strings.replace(GOOD, '[]', '{}')),
        "the request's chapters must be a list, not map");
    testing.assertEqual(
        refusalOf(strings.replace(GOOD, '[]', '[{"src":"a.md","content":""},{"src":"b.md"}]')),
        "the request's chapters.1.content must be a string, not missing");
}

func titleIsANumber() {
    bookText(json.decode('{"book":{"title":3}}'), "title");
}

func authorsAreText() {
    bookAuthors(json.decode('{"book":{"authors":"Ada"}}'));
}

func testTheBooksOwnFields() {
    def req as json.Value init json.decode('{"book":{"title":"T","authors":["Ada","Bo"]}}');
    testing.assertEqual(bookText($req, "title"), "T");
    testing.assertEqual(bookText($req, "description"), "");
    testing.assertEqual(bookAuthors($req), ["Ada", "Bo"]);
    testing.assertThrows("titleIsANumber", "plugin");
    testing.assertThrows("authorsAreText", "plugin");
}

# --- blocks -------------------------------------------------------------

# The kinds of a chapter's lines, a blank one as ".".
func kindsOf(content as string) {
    def out as list of string;
    for (def kind in blocksIn($content).kinds) {
        if ($kind == "") {
            $out[] = ".";
        } else {
            $out[] = $kind;
        }
    }
    return strings.join($out, " ");
}

func testEveryLineHasItsKind() {
    testing.assertEqual(kindsOf("# A\ntext\n\n    code\n***"), "heading text . code rule");
    testing.assertEqual(kindsOf("Two\nlines\n==="), "heading heading heading");
    testing.assertEqual(kindsOf("text\n    more"), "text text");
    testing.assertEqual(kindsOf("<div>\nx\n\ny"), "html html . text");
    testing.assertEqual(kindsOf("<!-- a\n\nb -->\ny"), "html . html text");
    testing.assertEqual(kindsOf("<span>\nx\n\n<b>x</b> y"), "html html . text");
    testing.assertEqual(kindsOf("[a]: b\n'c'\ntext"), "definition definition text");
    testing.assertEqual(kindsOf("a | b\n--|--\n1 | 2"), "text text text");
}

func testCodeInAContainerIsCode() {
    testing.assertEqual(kindsOf("- a\n\n      code\n\n  text"), "text . code . text");
    testing.assertEqual(
        kindsOf("1. a\n   - b\n\n     ```\n     x\n     ```"),
        "text text . fence fence fence");
    testing.assertEqual(kindsOf("> ```\n> x\ntext"), "fence fence text");
    testing.assertEqual(kindsOf("- ```\n  x\n\ntext"), "fence fence fence text");
    testing.assertEqual(kindsOf("term\n: ```\n  x\n  ```"), "text fence fence fence");
}

func testAFenceKnowsItsContainer() {
    def nested as list of Fence init fencesIn("- a\n\n  ```js\n    b\n\n  c\n  ```\n");
    testing.assertEqual(len($nested), 1);
    testing.assertEqual($nested[0].body, "  b\n\nc\n");
    testing.assertEqual($nested[0].indent, "  ");
    testing.assertEqual($nested[0].width, 0);
    testing.assertTrue($nested[0].closed);
    def marker as Fence init fencesIn("1. ```\n   x\n   ```\n")[0];
    testing.assertEqual($marker.lead, "1. ");
    testing.assertEqual($marker.indent, "   ");
    testing.assertFalse($marker.quoted);
    def quoted as Fence init fencesIn("> - ```\n>   x\n>   ```\n")[0];
    testing.assertTrue($quoted.quoted);
    testing.assertEqual($quoted.indent, ">   ");
    testing.assertEqual($quoted.body, "x\n");
    # The item ends, and the fence with it.
    def cut as Fence init fencesIn("- ```\n  x\ntext\n")[0];
    testing.assertFalse($cut.closed);
    testing.assertEqual($cut.last, 1);
}

func nestedTooDeep() {
    blocksIn(strings.replicate(">", 200) + " x");
}

func testNestingHasALimit() {
    testing.assertThrows("nestedTooDeep", "limit");
}

func testLinkDefinitionsAreCollected() {
    def found as Blocks init blocksIn("[Foo  Bar]: /x\n[b]:\n/y\n\n[c] text\n");
    testing.assertTrue(maps.has($found.labels, labelKey("foo bar")));
    testing.assertTrue(maps.has($found.labels, labelKey("B")));
    testing.assertEqual(len($found.labels), 2);
}

func testCodeSpansAreCommonMarks() {
    def got as list of string;
    def text as string init 'a `b` ``c ` d`` \`e` f` `open';
    for (def span in codeSpans($text)) {
        $got[] = $text[$span.first..$span.last];
    }
    testing.assertEqual($got, ["`b`", "``c ` d``", "` f`"]);
}

func testCodeSpansAreBlankedAcrossLines() {
    def text as string init "a `b\nc` d\n\n`e\n\nf`";
    testing.assertEqual(
        withoutCodeSpans(strings.split($text, "\n"), blocksIn($text)),
        ["a ~~", "~~ d", "", "`e", "", "f`"]);
}

# --- a program that does not end ---------------------------------------

func testAHangingProgramIsKilledWithItsChildren() {
    def mark as string init fs.makeTempFile("", "pluginkit", ".pid");
    def began as time.Time init time.now();
    try {
        runWithin(["sh", "-c", "sleep 60 & echo $! > " + $mark + "; wait"], "", 1);
        throw Error{kind: "missed", message: "a hanging program passed"};
    } catch (e) {
        testing.assertEqual($e.kind, "timeout");
        testing.assertEqual($e.message, "sh did not finish within 1 s");
    }
    testing.assertTrue(time.milliseconds(time.sub(time.now(), $began)) < 10000);
    def pid as string init strings.trim(fs.readString($mark));
    fs.remove($mark);
    # A killed child may stay a zombie until init reaps it; it no longer runs.
    def state as os.Result init os.run(["ps", "-o", "stat=", "-p", $pid]);
    testing.assertTrue(strings.trim($state.stdout) == "" or
        strings.startsWith(strings.trim($state.stdout), "Z"));
}

func testCancellingPassesOutOfARun() {
    def t as task of string init spawn {
        try {
            runWithin(["sleep", "60"], "", 60);
        } catch (e) {
            return $e.kind;
        }
        return "";
    };
    time.sleep(time.fromMilliseconds(300));
    task.cancel($t);
    def kind as string init "cancelled";
    try {
        $kind = task.wait($t);
    } catch (e) {
        testing.assertEqual($e.kind, "cancelled");
    }
    testing.assertEqual($kind, "cancelled");
}

func timeoutOf(value as string) {
    return settingTimeout(json.decode('{"plugin":{"settings":{"timeoutSec":' + $value + '}}}'));
}

func negativeTimeout() {
    timeoutOf("-1");
}

func hugeTimeout() {
    timeoutOf("86401");
}

func testTheTimeoutSetting() {
    testing.assertEqual(timeoutOf("0"), 60);
    testing.assertEqual(timeoutOf("5"), 5);
    testing.assertThrows("negativeTimeout", "plugin");
    testing.assertThrows("hugeTimeout", "plugin");
}
