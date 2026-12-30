# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <jennifer@mplx.dev>
# pragma-jennifer-version: >=0.31.0

/**
 * Reference chapters written from Jennifer docblocks.
 *
 * A preprocessor. Where a chapter says
 *
 *     {{#apiref src}}
 *
 * the directive is replaced by the documentation of every `.j` file under that
 * path: the module summary, then each exported struct, function and constant,
 * with the types and descriptions its docblocks carry. A file or a directory
 * both work, and a directory is walked in sorted order so two builds agree.
 *
 * The parsing is `docblock.parse`, which is the blessed reader for the format,
 * so what appears here is what the source says rather than what a second parser
 * guessed. This program only decides what that data looks like as Markdown.
 *
 * Reference pages that are generated are the ones that stay true, and a chapter
 * that holds a directive is still a chapter: it keeps its title, its prose, and
 * its place in `SUMMARY.md`. The outline stays the author's.
 *
 * Paths are relative to where the build runs, not to the book, because source
 * code usually sits beside a book rather than inside it - `{{#apiref src}}` from
 * a project whose book is `docs/`. One that leads out of the directory the build
 * runs in, with `..`, an absolute path or a symbolic link, is refused, and so is
 * a file that is not a `.j` file.
 * @module apiref
 * @author mplx <jennifer@mplx.dev>
 * @license LGPL-3.0-only
 */
use fs;
use path;
use json;
use strings;
use convert;
use lists;
use regex;
use os;

import "docblock.j" as docblock;
import "./pluginkit.j" as kit;

# `{{#apiref path}}`, alone on its line. A marker inside a sentence is prose
# about the syntax, which the chapter documenting this plugin is full of.
def const DIRECTIVE as string init '^[ \t]*\{\{#apiref[ \t]+([^}]+?)[ \t]*\}\}[ \t]*$';

# A line that starts like a directive; one that does not then match DIRECTIVE
# is malformed.
def const OPENER as string init '^[ \t]*\{\{#apiref';

# A directive with a backslash in front of it prints itself, which is how a book
# documents the syntax.
def const ESCAPED as string init '^([ \t]*)\\(\{\{#apiref.*)$';

def const SETTINGS as list of string init ["depth", "private"];

# The deepest level a module's heading may take: its members' are one deeper,
# and Markdown stops at six.
def const MAX_DEPTH as int init 5;

func hashes(level as int) {
    return strings.replicate("#", $level);
}

# Prose from a docblock is already Markdown - the format is written for people
# to read in the source - so it passes through. Blank summaries are dropped
# rather than printed as empty paragraphs.
func prose(summary as string, description as string) {
    def out as list of string;
    if (strings.trim($summary) != "") {
        $out[] = strings.trim($summary);
    }
    if (strings.trim($description) != "") {
        $out[] = strings.trim($description);
    }
    return $out;
}

# A table of named things - a function's parameters or a struct's fields.
#
# One string rather than a list of them, because every piece this program
# produces is a *block* and blocks are joined with a blank line between. A table
# whose rows were blocks would be six paragraphs that happen to contain pipes.
func table(items as list of docblock.ParamDoc, heading as string) {
    if (len($items) == 0) {
        return "";
    }
    def out as list of string;
    $out[] = "| " + $heading + " | Type | |";
    $out[] = "| --- | --- | --- |";
    for (def item in $items) {
        def kind as string init "";
        if ($item.type != "") {
            $kind = "`" + $item.type + "`";
        }
        $out[] = "| `" + $item.name + "` | " + $kind + " | " + $item.description + " |";
    }
    return strings.join($out, "\n");
}

# The signature, rebuilt from what the docblock names. It is the parameter list
# a caller writes, which is what a reference page is read for.
func signature(f as docblock.FuncDoc) {
    def parts as list of string;
    for (def p in $f.params) {
        if ($p.type == "") {
            $parts[] = $p.name;
        } else {
            $parts[] = $p.name + " as " + $p.type;
        }
    }
    return $f.name + "(" + strings.join($parts, ", ") + ")";
}

# --- rendering one file ----------------------------------------------

# The heading is the bare name, so the anchor a reader links to is `#distance`
# rather than the whole signature slugified. The signature goes underneath, in a
# fenced block, where Grimoire's own highlighter colours it.
func funcSection(f as docblock.FuncDoc, level as int) {
    def out as list of string;
    $out[] = hashes($level) + " `" + $f.name + "`";
    $out[] = "```jennifer\n" + signature($f) + "\n```";
    for (def p in prose($f.summary, $f.description)) {
        $out[] = $p;
    }
    def params as string init table($f.params, "Parameter");
    if ($params != "") {
        $out[] = $params;
    }
    if ($f.returns.type != "") {
        $out[] = "**Returns** `" + $f.returns.type + "` " + $f.returns.description;
    }
    for (def t in $f.throws) {
        $out[] = "**Throws** `" + $t.type + "` " + $t.description;
    }
    if ($f.deprecated != "") {
        $out[] = "**Deprecated.** " + $f.deprecated;
    }
    return $out;
}

func structSection(s as docblock.StructDoc, level as int) {
    def out as list of string;
    $out[] = hashes($level) + " `" + $s.name + "`";
    for (def p in prose($s.summary, $s.description)) {
        $out[] = $p;
    }
    def fields as string init table($s.fields, "Field");
    if ($fields != "") {
        $out[] = $fields;
    }
    if ($s.deprecated != "") {
        $out[] = "**Deprecated.** " + $s.deprecated;
    }
    return $out;
}

func constSection(c as docblock.ConstDoc, level as int) {
    def out as list of string;
    def kind as string init "";
    if ($c.type != "") {
        $kind = " `" + $c.type + "`";
    }
    $out[] = hashes($level) + " `" + $c.name + "`" + $kind;
    for (def p in prose($c.summary, $c.description)) {
        $out[] = $p;
    }
    return $out;
}

# One file: its module preamble, then what it exports, in the order the source
# declares it. `private` brings in what it does not export, for a book
# documenting a tree it also maintains.
func fileSection(file as string, level as int, private as bool) {
    def doc as docblock.FileDoc init docblock.parse(fs.readString($file));
    def out as list of string;
    def name as string init path.base($file);
    if (strings.endsWith($name, ".j")) {
        $name = $name[..len($name) - 2];
    }
    $out[] = hashes($level) + " `" + $name + "`";
    for (def p in prose($doc.module.summary, $doc.module.description)) {
        $out[] = $p;
    }
    for (def s in $doc.structs) {
        if ($s.exported or $private) {
            for (def line in structSection($s, $level + 1)) {
                $out[] = $line;
            }
        }
    }
    for (def f in $doc.funcs) {
        if ($f.exported or $private) {
            for (def line in funcSection($f, $level + 1)) {
                $out[] = $line;
            }
        }
    }
    for (def c in $doc.consts) {
        if ($c.exported or $private) {
            for (def line in constSection($c, $level + 1)) {
                $out[] = $line;
            }
        }
    }
    return $out;
}

# Every `.j` file under a path, sorted, so the chapter reads the same on every
# build. A single file is a path too.
func sourcesUnder(root as string) {
    if (fs.isFile($root)) {
        if (not strings.endsWith($root, ".j")) {
            kit.fail($root + ": not a Jennifer source, a `.j` file");
        }
        return [$root];
    }
    if (not fs.isDir($root)) {
        kit.fail($root + ": no such file or directory");
    }
    def out as list of string;
    for (def st in fs.walk($root)) {
        if ($st.isDir or not strings.endsWith($st.path, ".j")) {
            continue;
        }
        # A test overlay documents the tests, not the module.
        if (strings.endsWith($st.path, "_test.j")) {
            continue;
        }
        $out[] = $st.path;
    }
    if (len($out) == 0) {
        kit.fail($root + ": no Jennifer sources here");
    }
    return lists.sort($out);
}

# Refuse a path outside `base`, the directory the build runs in, with every
# symbolic link followed.
func inside(base as string, wanted as string) {
    def target as string init $wanted;
    if (not path.isAbs($target)) {
        $target = path.join($base, $target);
    }
    if (not fs.exists($target)) {
        kit.fail($wanted + ": no such file or directory");
    }
    def realBase as string init strings.trimSuffix(fs.realpath($base), "/");
    if (not strings.startsWith(fs.realpath($target) + "/", $realBase + "/")) {
        kit.fail($wanted + ": outside the directory the build runs in");
    }
}

# What one directive line stands for, refused at its place in the chapter.
func expanded(at as Place, line as string, level as int, private as bool) {
    def m as regex.Match init regex.find(DIRECTIVE, $line);
    if (len($m.groups) == 0) {
        kit.failAt(
            "plugin",
            $at.chapter,
            $at.line,
            "not a directive: " + strings.trim($line) +
                ' (write {{#apiref PATH}} alone on the line)');
    }
    try {
        def wanted as string init strings.trim($m.groups[0]);
        inside($at.base, $wanted);
        return reference($wanted, $level, $private);
    } catch (e) {
        kit.failAt($e.kind, $at.chapter, $at.line, $e.message);
    }
}

func reference(root as string, level as int, private as bool) {
    def out as list of string;
    for (def file in sourcesUnder($root)) {
        for (def line in fileSection($file, $level, $private)) {
            $out[] = $line;
        }
    }
    return strings.join($out, "\n\n");
}

# --- expanding a chapter ---------------------------------------------

# Where a directive is: the build's directory, the chapter and the line.
def struct Place {
    base as string,
    chapter as string,
    line as int
};

/**
 * One chapter with its `{{#apiref}}` directives expanded.
 *
 * A directive stands alone on its line; one inside a sentence is prose about
 * the syntax. A line that carries a backslash in front of a directive prints
 * the directive instead of following it, which is how a book documents it.
 * @param base {string} the directory the build runs in
 * @param chapter {string} the chapter's `src`, for the messages
 * @param content {string} the chapter's Markdown
 * @param level {int} the heading level a module gets
 * @param private {bool} whether to document what a module does not export
 * @return {string} the chapter, expanded
 * @throws {Error} at the chapter and line, kind "plugin" for a malformed
 *   directive and one that names a path with no sources or outside `base`
 */
export func expand(
    base as string,
    chapter as string,
    content as string,
    level as int,
    private as bool) as string {
    def out as list of string;
    def at as Place init Place{base: $base, chapter: $chapter, line: 0};
    for (def line in strings.split($content, "\n")) {
        $at.line = $at.line + 1;
        def esc as regex.Match init regex.find(ESCAPED, $line);
        if (len($esc.groups) > 0) {
            $out[] = $esc.groups[0] + $esc.groups[1];
            continue;
        }
        if (not regex.matches(OPENER, $line)) {
            $out[] = $line;
            continue;
        }
        $out[] = expanded($at, $line, $level, $private);
    }
    return strings.join($out, "\n");
}

/**
 * Answer one request with the reply Grimoire reads. Grimoire calls this
 * in-process; the launcher prints it through `run`.
 * @param request {string} the JSON request
 * @return {string} the JSON reply
 * @throws {Error} kind "plugin" for a request or a book it cannot answer
 */
export func reply(request as string) as string {
    def req as json.Value init kit.request($request, "preprocessor");
    kit.checkSettings($req, SETTINGS);
    def level as int init kit.settingInt($req, "depth", 2);
    if ($level < 1 or $level > MAX_DEPTH) {
        kit.fail("setting `depth` must be 1 to " + convert.toString(MAX_DEPTH));
    }
    def private as bool init kit.settingBool($req, "private", false);
    def replies as list of string;
    for (def i in 0..json.length($req, "/chapters")) {
        def at as string init "/chapters/" + convert.toString($i);
        def content as string init json.asString($req, $at + "/content");
        def src as string init json.asString($req, $at + "/src");
        def out as string init expand(os.cwd(), $src, $content, $level, $private);
        if ($out != $content) {
            $replies[] = kit.chapterReply($src, $out);
        }
    }
    return kit.preprocessorReply($replies);
}

/**
 * The launcher's entry point: print `reply(request)` and return 0, or report
 * what it threw on stderr and return 1.
 * @param request {string} the JSON request from stdin
 * @return {int} the exit status
 */
export func run(request as string) as int {
    return kit.run("grimoire-apiref", reply, $request);
}
