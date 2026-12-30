# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <jennifer@mplx.dev>
# pragma-jennifer-version: >=0.31.0
# pragma-jennifer-capability: exec

/**
 * A `Last updated` line on each chapter, from git.
 *
 * A preprocessor. The date is the last commit that touched the chapter, asked
 * of git once per file, and it is appended to the chapter it belongs to.
 *
 * The date comes from history rather than from the filesystem on purpose. A
 * fresh checkout stamps every file with the moment it was cloned, so a build
 * from one would claim the whole book changed today - which is worse than saying
 * nothing, because a reader has no way to tell the difference.
 *
 * A book that is not in a git checkout, and a chapter with no commit behind it,
 * both get nothing added. Neither is an error: a tarball is a perfectly good way
 * to build a book, and a chapter written this morning is simply not in history
 * yet. A checkout git cannot answer for is one: git missing or refusing the
 * repository, and a shallow clone, where git gives the newest commit's date to
 * every file.
 * @module lastmod
 * @author mplx <jennifer@mplx.dev>
 * @license LGPL-3.0-only
 */
use json;
use strings;
use convert;
use fs;
use path;
import "./pluginkit.j" as kit;

# strftime, because that is what git's `--date=format:` takes and what Jennifer's
# own `time.format` takes. The date is asked of git already formatted, so there
# is no parsing here and no second idea of what a date looks like.
def const DEFAULT_FORMAT as string init "%Y-%m-%d";
def const DEFAULT_LABEL as string init "Last updated";

def const SETTINGS as list of string init ["format", "label"];

# Whether a directory lies in a git checkout: it, or one above it, has a `.git`.
# Looked up in the filesystem, so that git failing is not taken for an answer.
func isCheckout(dir as string) {
    def at as string init fs.realpath($dir);
    while (not fs.exists(path.join($at, ".git"))) {
        if (path.dir($at) == $at) {
            return false;
        }
        $at = path.dir($at);
    }
    return true;
}

# What git answers in a directory. Paths are taken as written, not as patterns.
func git(dir as string, args as list of string) {
    def argv as list of string init ["git", "--literal-pathspecs", "-C", $dir];
    for (def arg in $args) {
        $argv[] = $arg;
    }
    def ran as kit.Ran init kit.runProgram($argv, "");
    if (not $ran.started) {
        kit.fail("cannot run git (" + $ran.message + "); install git, or build without lastmod");
    }
    return $ran;
}

# Refuse with git's own message.
func refused(ran as kit.Ran) {
    kit.fail("git cannot date the chapters: " + $ran.message);
}

# Whether a checkout has any commit to date a chapter by, refusing one git
# cannot read and a shallow one.
func hasHistory(dir as string) {
    def shallow as kit.Ran init git($dir, ["rev-parse", "--is-shallow-repository"]);
    if ($shallow.exitCode != 0) {
        refused($shallow);
    }
    if (strings.trim($shallow.stdout) == "true") {
        kit.fail("the checkout is shallow, so git cannot date a chapter; fetch the full history " +
            "(`fetch-depth: 0`, or `git fetch --unshallow`)");
    }
    # With -q a repository without a commit is exit status 1, a failure 128.
    def head as kit.Ran init git($dir, ["rev-parse", "-q", "--verify", "HEAD"]);
    if ($head.exitCode > 1) {
        refused($head);
    }
    return $head.exitCode == 0;
}

/**
 * The date of the last commit that touched one file, already formatted.
 *
 * git does the formatting: `--date=format:` takes the same strftime layout the
 * configuration does, which keeps one idea of what a date looks like rather than
 * two. An untracked file gives "".
 * @param dir {string} the directory to ask git in
 * @param file {string} the file, relative to that directory
 * @param format {string} a strftime layout
 * @return {string} the date, or "" when git has nothing to say about the file
 * @throws {Error} kind "plugin" when git cannot be run, or fails
 */
export func dateOf(dir as string, file as string, format as string) as string {
    def result as kit.Ran init git(
        $dir,
        ["log", "-1", "--date=format:" + $format, "--format=%ad", "--", $file]);
    if ($result.exitCode != 0) {
        refused($result);
    }
    return strings.trim($result.stdout);
}

/**
 * A chapter with its date on the end.
 *
 * The line is emphasised Markdown rather than markup, so it reaches the site,
 * the printable book and the EPUB alike, and a book can style it with the
 * selector its theme already has for emphasis.
 * @param content {string} the chapter
 * @param label {string} the words in front of the date
 * @param date {string} the date, already formatted
 * @return {string} the chapter, with the line appended
 */
export func stamped(content as string, label as string, date as string) as string {
    if ($date == "") {
        return $content;
    }
    def body as string init $content;
    while (strings.endsWith($body, "\n")) {
        $body = $body[..len($body) - 1];
    }
    return $body + "\n\n*" + $label + ": " + $date + "*\n";
}

# The settings, with their defaults.
func formatOf(req as json.Value) {
    return kit.settingText($req, "format", DEFAULT_FORMAT);
}

func labelOf(req as json.Value) {
    return kit.settingText($req, "label", DEFAULT_LABEL);
}

/**
 * The reply for one request: every chapter that has a date, and no others.
 *
 * A book that is not a checkout replies with no chapters at all rather than
 * asking git about each one in turn, which is one process per chapter to be told
 * the same thing every time.
 * @param req {json.Value} the decoded request
 * @return {string} the JSON reply
 * @throws {Error} kind "plugin" for a bad setting, a git that cannot be run or
 *   fails, and a shallow checkout
 */
export func replyFor(req as json.Value) as string {
    kit.checkSettings($req, SETTINGS);
    def root as string init json.asString($req, "/book/src");
    def replies as list of string;
    if (isCheckout($root) and hasHistory($root)) {
        def format as string init formatOf($req);
        def label as string init labelOf($req);
        for (def i in 0..json.length($req, "/chapters")) {
            def at as string init "/chapters/" + convert.toString($i);
            def src as string init json.asString($req, $at + "/src");
            def content as string init json.asString($req, $at + "/content");
            def out as string init stamped($content, $label, dateOf($root, $src, $format));
            if ($out != $content) {
                $replies[] = kit.chapterReply($src, $out);
            }
        }
    }
    return kit.preprocessorReply($replies);
}

/**
 * Answer one request with the reply Grimoire reads. Grimoire calls this
 * in-process; the launcher prints it through `run`.
 * @param request {string} the JSON request
 * @return {string} the JSON reply
 * @throws {Error} kind "plugin" for a request or a book it cannot answer
 */
export func reply(request as string) as string {
    return replyFor(kit.request($request, "preprocessor"));
}

/**
 * The launcher's entry point: print `reply(request)` and return 0, or report
 * what it threw on stderr and return 1.
 * @param request {string} the JSON request from stdin
 * @return {int} the exit status
 */
export func run(request as string) as int {
    return kit.run("grimoire-lastmod", reply, $request);
}
