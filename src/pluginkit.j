# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <jennifer@mplx.dev>
# pragma-jennifer-version: >=0.31.0

/**
 * The plugin kit: what a Grimoire plugin written in Jennifer needs from the
 * contract, written once.
 *
 * It is the `@jennifer/plugins` deck's, which Grimoire, Cantrip and the
 * plugins in their own repositories vendor: `import "@jennifer/plugins/pluginkit.j"`.
 * The preprocessors beside it in the deck import it as `./pluginkit.j`.
 *
 * The file imports nothing but the standard library, so it works in a plugin
 * that takes nothing else from the deck.
 *
 * What it covers: reading and checking a request, the features (`files`,
 * `mathml`), the `reply` entry point and the `run` wrapper a launcher exits
 * through, building replies, settings, errors, what each line of a chapter is
 * (fences and other code, prose, headings, HTML) and its code spans, links into
 * `_generated`, content-hash names, and running another program. Bounded
 * concurrent work is in `pluginwork.j`, a module of its own that only a plugin
 * running work in parallel imports.
 * @module pluginkit
 * @author mplx <jennifer@mplx.dev>
 * @license LGPL-3.0-only
 */
use io;
use os;
use fs;
use path;
use json;
use strings;
use lists;
use maps;
use convert;
use regex;
use hash;
use math;
use encoding;

# The contract version: what a request carries and a reply has to claim.
def const API as int init 1;

# What a request offers on top of api 1, and the Grimoire that first offered
# each. A list rather than a version bump, because each only adds fields.
#
# - `files`: a preprocessor's own directory for generated files.
# - `mathml`: a `<math>` element in a chapter reaches every edition: the site
#   and the EPUB carry it, the printable book prints its TeX annotation, and the
#   search index leaves it out.
def const FEATURES as list of string init ["files", "mathml"];
def const FILES_SINCE as string init "0.5.0";
def const SINCE as map of string to string init {"files": "0.5.0", "mathml": "0.5.0"};

# The directory under `book.src` that generated files are treated as lying in.
def const GENERATED as string init "_generated";

# Keys of a plugin's table that are Grimoire's own: the program and its
# arguments. They reach the plugin in `plugin.settings` with everything else.
def const RESERVED as list of string init ["command", "args"];

# --- the contract -----------------------------------------------------

/**
 * The contract version this kit speaks: `1`.
 * @return {int} the api number
 */
export func api() as int {
    return API;
}

/**
 * The features the Grimoire this kit ships with offers.
 * @return {list of string} the feature names
 */
export func features() as list of string {
    return FEATURES;
}

/**
 * The Grimoire version that first offered the `files` feature.
 * @return {string} a version number
 */
export func filesSince() as string {
    return FILES_SINCE;
}

# The request as JSON. Text that is not JSON at all is the same failure as any
# other bad request, so it carries this module's kind; a cap the decoder hit
# stays "limit".
func decodeRequest(text as string) {
    try {
        return json.decode($text);
    } catch (e) {
        if ($e.kind == "limit") {
            throw $e;
        }
        fail("the request is not JSON: " + $e.message);
    }
}

/**
 * Read a request and check that it is one this plugin can answer: something
 * on stdin, api 1, the kind of plugin it is, and for a preprocessor the
 * chapters and `book.src`.
 * @param text {string} the request as read from stdin
 * @param kind {string} "preprocessor" or "renderer": what this plugin is
 * @return {json.Value} the decoded request
 * @throws {Error} kind "plugin" for an empty request, one that is not a JSON
 *   object or lacks a field or has one of another type, another api or the
 *   other kind
 */
export func request(text as string, kind as string) as json.Value {
    if (strings.trim($text) == "") {
        fail("no request on stdin");
    }
    def req as json.Value init decodeRequest($text);
    if (json.typeOf($req) != "map") {
        fail("the request is not a JSON object");
    }
    if (json.typeOf($req, "/api") != "int") {
        fail("the request has no api number");
    }
    if (json.typeOf($req, "/kind") != "string") {
        fail("the request has no kind");
    }
    if (json.asInt($req, "/api") != API) {
        fail("this plugin speaks api " + convert.toString(API) +
            ", the request speaks " + convert.toString(json.asInt($req, "/api")));
    }
    if (json.asString($req, "/kind") != $kind) {
        fail("this is a " + $kind + "; the request asks for a " + json.asString($req, "/kind"));
    }
    if ($kind == "preprocessor") {
        checkChapters($req);
    }
    return $req;
}

# The fields every preprocessor reads.
func checkChapters(req as json.Value) {
    needField($req, "/book", "map", "an object");
    needField($req, "/book/src", "string", "a string");
    needField($req, "/chapters", "list", "a list");
    for (def i in 0..json.length($req, "/chapters")) {
        def at as string init "/chapters/" + convert.toString($i);
        needField($req, $at, "map", "an object");
        needField($req, $at + "/src", "string", "a string");
        needField($req, $at + "/content", "string", "a string");
    }
}

# A field of the request that has to be there, as `want`.
func needField(req as json.Value, at as string, want as string, article as string) {
    def got as string init json.typeOf($req, $at);
    if ($got != $want) {
        fail("the request's " + strings.replace($at[1..], "/", ".") + " must be " + $article +
            ", not " + $got);
    }
}

/**
 * One of the book's own strings: `title`, `description`, `language`.
 * @param req {json.Value} the decoded request
 * @param key {string} the key in `book`
 * @return {string} the value, or "" when the request leaves it out
 * @throws {Error} kind "plugin" when it is not a string
 */
export func bookText(req as json.Value, key as string) as string {
    def at as string init "/book/" + pointerKey($key);
    if (json.typeOf($req, $at) == "missing") {
        return "";
    }
    needField($req, $at, "string", "a string");
    return json.asString($req, $at);
}

/**
 * The book's authors.
 * @param req {json.Value} the decoded request
 * @return {list of string} the names; none when the request leaves them out
 * @throws {Error} kind "plugin" when they are not a list of strings
 */
export func bookAuthors(req as json.Value) as list of string {
    def out as list of string;
    if (json.typeOf($req, "/book/authors") == "missing") {
        return $out;
    }
    needField($req, "/book/authors", "list", "a list of strings");
    for (def i in 0..json.length($req, "/book/authors")) {
        def at as string init "/book/authors/" + convert.toString($i);
        needField($req, $at, "string", "a string");
        $out[] = json.asString($req, $at);
    }
    return $out;
}

/**
 * Report a failure the way a plugin does: `NAME: message` on stderr, status 1.
 * A launcher's module ends its `run` with this in its `catch`.
 * @param name {string} the program's name, `grimoire-NAME`
 * @param message {string} what went wrong
 * @return {int} 1, the status to exit with
 */
export func report(name as string, message as string) as int {
    io.eprintf("%s: %s\n", $name, $message);
    return 1;
}

/**
 * The launcher's half of a plugin: answer the request on stdin with `reply`,
 * print the reply on stdout and return 0, or report what `reply` threw on
 * stderr and return 1.
 *
 * A plugin module exports `reply(request)`, which Grimoire calls in-process,
 * and `run(request)` for its launcher, which is this with the plugin's name:
 * `return kit.run("grimoire-NAME", reply, $request);`. Both modes then answer a
 * request with the same bytes.
 * @param name {string} the program's name, `grimoire-NAME`
 * @param reply {func} the module's `reply`: request text in, reply text out
 * @param request {string} the request as read from stdin
 * @return {int} the status to exit with
 */
export func run(name as string, reply as func(string) as string, request as string) as int {
    try {
        io.printf("%s", $reply($request));
        return 0;
    } catch (e) {
        return report($name, $e.message);
    }
}

/**
 * Whether a request offers a feature.
 * @param req {json.Value} the decoded request
 * @param name {string} the feature, such as "files"
 * @return {bool} true when `features` lists it
 */
export func hasFeature(req as json.Value, name as string) as bool {
    if (json.typeOf($req, "/features") != "list") {
        return false;
    }
    for (def i in 0..json.length($req, "/features")) {
        def at as string init "/features/" + convert.toString($i);
        if (json.typeOf($req, $at) == "string" and json.asString($req, $at) == $name) {
            return true;
        }
    }
    return false;
}

/**
 * Refuse a Grimoire that does not offer a feature, naming the version that
 * first did.
 * @param req {json.Value} the decoded request
 * @param name {string} the feature, such as "mathml"
 * @throws {Error} kind "plugin" when the request does not offer it
 */
export func requireFeature(req as json.Value, name as string) as null {
    if (hasFeature($req, $name)) {
        return;
    }
    def since as string init "a later version";
    if (maps.has(SINCE, $name)) {
        $since = SINCE[$name] + " or later";
    }
    fail("this plugin needs Grimoire " + $since + ", whose requests offer the `" + $name +
        "` feature; this one does not");
}

/**
 * The directory a preprocessor writes generated files into, refusing a
 * Grimoire that has none to offer.
 * @param req {json.Value} the decoded request
 * @return {string} `plugin.files`, an absolute directory that exists
 * @throws {Error} kind "plugin" naming the Grimoire version needed, when the
 *   request does not offer `files`
 */
export func requireFiles(req as json.Value) as string {
    requireFeature($req, "files");
    if (json.typeOf($req, "/plugin/files") != "string" or
        not fs.isDir(json.asString($req, "/plugin/files"))) {
        fail("the request offers `files` but plugin.files is not a directory");
    }
    return json.asString($req, "/plugin/files");
}

# --- replies ----------------------------------------------------------

/**
 * One chapter of a preprocessor's reply.
 * @param src {string} the chapter's `src`
 * @param content {string} its new Markdown
 * @return {string} the chapter as a JSON object
 */
export func chapterReply(src as string, content as string) as string {
    return '{"src":' + json.encode($src) + ',"content":' + json.encode($content) + '}';
}

/**
 * A preprocessor's reply: the chapters it changed, and no others.
 * @param chapters {list of string} what `chapterReply` built, in book order
 * @return {string} the reply
 */
export func preprocessorReply(chapters as list of string) as string {
    return '{"api":' + convert.toString(API) + ',"chapters":[' + strings.join($chapters, ",") +
        ']}';
}

# A list of strings as a JSON array.
func encodedList(items as list of string) {
    def out as list of string;
    for (def item in $items) {
        $out[] = json.encode($item);
    }
    return '[' + strings.join($out, ",") + ']';
}

/**
 * A renderer's reply: what it wrote and what it wants said. An empty list is
 * left out, as the contract allows.
 * @param written {list of string} paths it wrote, under `book.out`
 * @param warnings {list of string} warnings for the build to print
 * @return {string} the reply
 */
export func rendererReply(written as list of string, warnings as list of string) as string {
    def out as string init '{"api":' + convert.toString(API);
    if (len($written) > 0) {
        $out = $out + ',"written":' + encodedList($written);
    }
    if (len($warnings) > 0) {
        $out = $out + ',"warnings":' + encodedList($warnings);
    }
    return $out + '}';
}

# --- errors -----------------------------------------------------------

/**
 * Refuse, with kind "plugin". A plugin's module throws rather than exits, so a
 * test can catch it; its `run` turns the throw into a status.
 * @param message {string} what is wrong
 * @throws {Error} kind "plugin"
 */
export func fail(message as string) as null {
    throw Error{kind: "plugin", message: $message, file: "", line: 0, col: 0};
}

/**
 * Refuse with a place in the book. The message starts `chapter:line: `,
 * because the message is what reaches the reader; `file` and `line` carry the
 * same for a caller that catches it.
 * @param kind {string} "plugin", or "limit" for a reached cap
 * @param chapter {string} the chapter's `src`
 * @param line {int} the line, from 1
 * @param message {string} what is wrong there
 * @throws {Error} of the kind given
 */
export func failAt(kind as string, chapter as string, line as int, message as string) as null {
    throw Error{
        kind: $kind,
        message: $chapter + ":" + convert.toString($line) + ": " + $message,
        file: $chapter,
        line: $line,
        col: 0
    };
}

/**
 * Refuse because a cap was reached: kind "limit", the generic kind every
 * library uses for a size, count or depth cap.
 * @param message {string} which cap, and its value
 * @throws {Error} kind "limit"
 */
export func limit(message as string) as null {
    throw Error{kind: "limit", message: $message, file: "", line: 0, col: 0};
}

# --- settings ---------------------------------------------------------

/**
 * Grimoire's own keys in a plugin's table, `command` and `args`.
 * @return {list of string} the reserved keys
 */
export func reservedKeys() as list of string {
    return RESERVED;
}

/**
 * A key as one segment of a JSON pointer (RFC 6901): `~` and `/` escaped.
 * @param key {string} a settings key, which may hold either
 * @return {string} the segment
 */
export func pointerKey(key as string) as string {
    return strings.replace(strings.replace($key, "~", "~0"), "/", "~1");
}

# The pointer to one setting.
func settingAt(key as string) {
    return "/plugin/settings/" + pointerKey($key);
}

func wrongType(key as string, want as string, req as json.Value) {
    fail("setting `" + $key + "` must be " + $want + ", not " +
        json.typeOf($req, settingAt($key)));
}

/**
 * Whether the table sets a key.
 * @param req {json.Value} the decoded request
 * @param key {string} the key
 * @return {bool} true when it is there
 */
export func hasSetting(req as json.Value, key as string) as bool {
    return json.has($req, settingAt($key));
}

/**
 * The keys the table sets, in its order, without Grimoire's own.
 * @param req {json.Value} the decoded request
 * @return {list of string} the plugin's keys
 */
export func settingKeys(req as json.Value) as list of string {
    def out as list of string;
    if (json.typeOf($req, "/plugin/settings") != "map") {
        return $out;
    }
    for (def key in json.keys($req, "/plugin/settings")) {
        if (not lists.contains(RESERVED, $key)) {
            $out[] = $key;
        }
    }
    return $out;
}

/**
 * Refuse a key the plugin does not know. Grimoire's `command` and `args` are
 * always allowed.
 * @param req {json.Value} the decoded request
 * @param known {list of string} the plugin's own keys
 * @throws {Error} kind "plugin" naming the key and the ones there are
 */
export func checkSettings(req as json.Value, known as list of string) as null {
    if (json.typeOf($req, "/plugin/settings") == "missing") {
        return;
    }
    if (json.typeOf($req, "/plugin/settings") != "map") {
        fail("plugin.settings is not an object");
    }
    for (def key in settingKeys($req)) {
        if (not lists.contains($known, $key)) {
            fail("unknown setting `" + $key + "`; the settings are " + strings.join($known, ", "));
        }
    }
}

/**
 * A string setting.
 * @param req {json.Value} the decoded request
 * @param key {string} the key
 * @param fallback {string} the value when it is not set
 * @return {string} the value
 * @throws {Error} kind "plugin" when it is set to something else
 */
export func settingText(req as json.Value, key as string, fallback as string) as string {
    if (not hasSetting($req, $key)) {
        return $fallback;
    }
    if (json.typeOf($req, settingAt($key)) != "string") {
        wrongType($key, "a string", $req);
    }
    return json.asString($req, settingAt($key));
}

/**
 * A true-or-false setting.
 * @param req {json.Value} the decoded request
 * @param key {string} the key
 * @param fallback {bool} the value when it is not set
 * @return {bool} the value
 * @throws {Error} kind "plugin" when it is set to something else
 */
export func settingBool(req as json.Value, key as string, fallback as bool) as bool {
    if (not hasSetting($req, $key)) {
        return $fallback;
    }
    if (json.typeOf($req, settingAt($key)) != "bool") {
        wrongType($key, "true or false", $req);
    }
    return json.asBool($req, settingAt($key));
}

/**
 * A whole-number setting.
 * @param req {json.Value} the decoded request
 * @param key {string} the key
 * @param fallback {int} the value when it is not set
 * @return {int} the value
 * @throws {Error} kind "plugin" when it is set to something else
 */
export func settingInt(req as json.Value, key as string, fallback as int) as int {
    if (not hasSetting($req, $key)) {
        return $fallback;
    }
    if (json.typeOf($req, settingAt($key)) != "int") {
        wrongType($key, "a whole number", $req);
    }
    return json.asInt($req, settingAt($key));
}

/**
 * A number setting, written with or without a fraction.
 * @param req {json.Value} the decoded request
 * @param key {string} the key
 * @param fallback {float} the value when it is not set
 * @return {float} the value
 * @throws {Error} kind "plugin" when it is set to something else
 */
export func settingNumber(req as json.Value, key as string, fallback as float) as float {
    if (not hasSetting($req, $key)) {
        return $fallback;
    }
    def t as string init json.typeOf($req, settingAt($key));
    if ($t == "int") {
        return convert.toFloat(json.asInt($req, settingAt($key)));
    }
    if ($t != "float") {
        wrongType($key, "a number", $req);
    }
    return json.asFloat($req, settingAt($key));
}

/**
 * A list-of-strings setting.
 * @param req {json.Value} the decoded request
 * @param key {string} the key
 * @param fallback {list of string} the value when it is not set
 * @return {list of string} the value
 * @throws {Error} kind "plugin" when it is set to something else
 */
export func settingTexts(
    req as json.Value,
    key as string,
    fallback as list of string) as list of string {
    if (not hasSetting($req, $key)) {
        return $fallback;
    }
    if (json.typeOf($req, settingAt($key)) != "list") {
        wrongType($key, "a list of strings", $req);
    }
    def out as list of string;
    for (def i in 0..json.length($req, settingAt($key))) {
        def at as string init settingAt($key) + "/" + convert.toString($i);
        if (json.typeOf($req, $at) != "string") {
            wrongType($key, "a list of strings", $req);
        }
        $out[] = json.asString($req, $at);
    }
    return $out;
}

/**
 * The keys of a table setting, `[preprocessor.NAME.key]`.
 * @param req {json.Value} the decoded request
 * @param key {string} the key
 * @return {list of string} its keys, in its order; none when it is not set
 * @throws {Error} kind "plugin" when it is set to something else
 */
export func settingTable(req as json.Value, key as string) as list of string {
    if (not hasSetting($req, $key)) {
        return [];
    }
    if (json.typeOf($req, settingAt($key)) != "map") {
        wrongType($key, "a table", $req);
    }
    return json.keys($req, settingAt($key));
}

# --- fences -----------------------------------------------------------

/**
 * One fenced code block, as CommonMark reads it.
 *
 * Lines are counted from 0 as `strings.split(content, "\n")` gives them; a line
 * number for a reader is `first + 1`.
 * @field first {int} the opening fence's line
 * @field last {int} the closing fence's line, or the chapter's last line when
 *   the fence is never closed
 * @field closed {bool} whether a closing fence was found
 * @field mark {string} "`" or "~"
 * @field size {int} how many of them open it
 * @field width {int} the opener's indentation in its container, in columns
 * @field indent {string} what to start a line with that takes the fence's
 *   place: the opener's indentation as written, the `>` of a block quote with
 *   it
 * @field info {string} the info string, trimmed
 * @field body {string} the content, without its container's prefix and the
 *   opener's indentation, each line ending in a newline; "" for an empty fence
 * @field lead {string} what stands in front of the fence on its first line:
 *   `indent`, or the list marker of an item the fence opens (`- `)
 * @field quoted {bool} whether it is in a block quote
 */
export def struct Fence {
    first as int,
    last as int,
    closed as bool,
    mark as string,
    size as int,
    width as int,
    indent as string,
    info as string,
    body as string,
    lead as string,
    quoted as bool
};

# An indentation: how many columns, tabs to the next multiple of four, and how
# many characters it spans.
def struct Leading {
    width as int,
    chars as int
};

/**
 * A line without the carriage return a CRLF file leaves on it.
 * @param line {string} one line
 * @return {string} the line
 */
export func chomp(line as string) as string {
    if (strings.endsWith($line, "\r")) {
        return $line[..len($line) - 1];
    }
    return $line;
}

# Only the first four characters can matter: four spaces or tabs already put a
# line past the three columns a fence may be indented, and every caller stops
# there. Splitting the whole line into characters was the scanner's main cost.
func leading(line as string) {
    def width as int init 0;
    def n as int init 0;
    def head as string init $line;
    if (len($head) > 4) {
        $head = $line[..4];
    }
    for (def ch in strings.chars($head)) {
        if ($ch == " ") {
            $width = $width + 1;
        } elseif ($ch == "\t") {
            $width = $width + 4 - $width % 4;
        } else {
            break;
        }
        $n = $n + 1;
    }
    return Leading{width: $width, chars: $n};
}

# How many times `mark` repeats from the start of `text`.
func runOf(text as string, mark as string) {
    def n as int init 0;
    for (def ch in strings.chars($text)) {
        if ($ch != $mark) {
            break;
        }
        $n = $n + 1;
    }
    return $n;
}

# What `openerOf` returns for a line that opens no fence. Built once: almost
# every line of a chapter is one.
def const NO_FENCE as Fence init Fence{
    first: 0,
    last: 0,
    closed: false,
    mark: "",
    size: 0,
    width: 0,
    indent: "",
    info: "",
    body: "",
    lead: "",
    quoted: false
};

/**
 * The fence a line opens, or one with `size` 0 when it opens none.
 *
 * CommonMark: up to three columns of indentation, three or more backticks or
 * tildes, then an info string, which after backticks may not hold a backtick.
 * Four columns is indented code, never a fence.
 * @param line {string} one line
 * @return {Fence} `mark`, `size`, `width`, `indent`, `lead` and `info` set
 */
export func openerOf(line as string) as Fence {
    def none as Fence init NO_FENCE;
    def text as string init chomp($line);
    # Most lines are prose: no backtick or tilde after the indentation means no
    # fence, and that is settled without measuring anything.
    def bare as string init strings.trimLeft($text);
    if ($bare == "" or not (strings.startsWith($bare, "`") or strings.startsWith($bare, "~"))) {
        return $none;
    }
    def lead as Leading init leading($text);
    if ($lead.width > 3) {
        return $none;
    }
    def rest as string init $text[$lead.chars..len($text)];
    if ($rest == "") {
        return $none;
    }
    def mark as string init $rest[..1];
    if ($mark != "`" and $mark != "~") {
        return $none;
    }
    def size as int init runOf($rest, $mark);
    if ($size < 3) {
        return $none;
    }
    def info as string init strings.trim($rest[$size..len($rest)]);
    if ($mark == "`" and strings.contains($info, "`")) {
        return $none;
    }
    $none.mark = $mark;
    $none.size = $size;
    $none.width = $lead.width;
    $none.indent = $text[..$lead.chars];
    $none.lead = $none.indent;
    $none.info = $info;
    return $none;
}

/**
 * Whether a line closes a fence: the same character, at least as many, up to
 * three columns in, and nothing after them but spaces.
 * @param line {string} one line
 * @param open {Fence} what `openerOf` read
 * @return {bool} true when it closes
 */
export func closes(line as string, open as Fence) as bool {
    def text as string init chomp($line);
    def lead as Leading init leading($text);
    if ($lead.width > 3) {
        return false;
    }
    def rest as string init $text[$lead.chars..len($text)];
    def size as int init runOf($rest, $open.mark);
    if ($size < $open.size) {
        return false;
    }
    return strings.trim($rest[$size..len($rest)]) == "";
}

/**
 * The language of a fence: its info string's first word.
 * @param info {string} the info string
 * @return {string} the language, or ""
 */
export func languageOf(info as string) as string {
    def trimmed as string init strings.trim($info);
    if ($trimmed == "") {
        return "";
    }
    return regex.split('\s+', $trimmed)[0];
}

# --- blocks -----------------------------------------------------------
#
# One line-by-line reading of a chapter, with CommonMark's block rules: which
# lines are code, prose, markup. The rules, and the two extensions with
# containers of their own (definition lists and footnotes), are those of the
# standard library's `markdown` module, which Grimoire and Cantrip render with.

/**
 * What the lines of a chapter are, one entry per line of
 * `strings.split(content, "\n")`.
 * @field kinds {list of string} "text" for prose (paragraphs, list items,
 *   table rows), "heading", "fence", "code" (indented), "html",
 *   "definition" (of a link reference), "rule", or "" for a blank line
 * @field starts {list of int} the first line of the paragraph, heading or
 *   other leaf block a line belongs to, -1 for a blank line; a table row
 *   starts itself
 * @field fences {list of Fence} the fenced code blocks, in order
 * @field labels {map of string to bool} the labels links are defined for, as
 *   `labelKey` writes them
 */
export def struct Blocks {
    kinds as list of string,
    starts as list of int,
    fences as list of Fence,
    labels as map of string to bool
};

# An open container: "quote", "item" (of a list), "desc" (a definition) or
# "note" (a footnote). `offset` is how far in the lines of the last three are;
# `bare` is the line of an item whose marker stands alone, else -1.
def struct Box {
    kind as string,
    offset as int,
    bare as int
};

# A line with a container's prefix taken off: what is left, and its column.
def struct Cut {
    ok as bool,
    rest as string,
    col as int
};

# A line with the prefixes of `count` open containers taken off.
def struct Place {
    count as int,
    rest as string,
    col as int
};

# A container a line opens, and what follows its marker.
def struct Opened {
    box as Box,
    rest as string,
    col as int
};

# A list marker: how far in the item's lines are, what follows it, and whether
# it can interrupt a paragraph.
def struct Marker {
    ok as bool,
    offset as int,
    rest as string,
    interrupts as bool
};

# The link reference definitions a paragraph starts with: how many of its
# lines they take, and their labels.
def struct Definitions {
    lines as int,
    labels as list of string
};

# Deeper than the renderer reads.
def const MAX_NESTING as int init 100;

# The characters a line that is not plain prose can start with.
def const STARTERS as string init " \t>#`~<=-+*_0123456789[|:";

# The tags that open an HTML block wherever they stand.
def const HTML_TAGS as string init "address|article|aside|base|basefont|blockquote|body|caption|" +
    "center|col|colgroup|dd|details|dialog|dir|div|dl|dt|fieldset|figcaption|figure|footer|form|" +
    "frame|frameset|h1|h2|h3|h4|h5|h6|head|header|hr|html|iframe|legend|li|link|main|menu|" +
    "menuitem|nav|noframes|ol|optgroup|option|p|param|search|section|summary|table|tbody|td|" +
    "tfoot|th|thead|title|tr|track|ul";
def const HTML_KNOWN as string init '(?i)^</?(?:' + HTML_TAGS + ')(?:[\s>]|/>|$)';

# Any other tag opens one when it is alone on its line.
def const HTML_ALONE as string init '^(?:<[A-Za-z][A-Za-z0-9-]*(?:\s+[A-Za-z_:][A-Za-z0-9_.:-]*' +
    '(?:\s*=\s*(?:[^\s"' + "'" + '=<>`]+|' + "'[^']*'" +
    '|"[^"]*"))?)*\s*/?>|</[A-Za-z][A-Za-z0-9-]*\s*>)\s*$';

# `[label]: destination "title"`, the title on the same line or the next.
def const DEFINITION as string init '^[ \t]*\[((?:[^\[\]\\]|\\.)+)\]:[ \t]*\n?[ \t]*' +
    '(?:<(?:[^<>\n\\]|\\.)*>|[^\s<]\S*)' +
    '(?:(?:[ \t]*\n[ \t]*|[ \t]+)' + '(?:"(?:[^"\\]|\\(?s:.))*"|' + "'(?:[^'\\\\]|\\\\(?s:.))*'" +
    '|\((?:[^()\\]|\\(?s:.))*\)))?[ \t]*(?:\n|$)';

func isBlank(line as string) {
    return strings.trimSet($line, " \t") == "";
}

# The leading spaces of a line whose indentation has no tabs left.
func indentOf(line as string) {
    return len($line) - len(strings.trimLeftSet($line, " "));
}

# The tabs in a line's indentation as spaces, to four-column stops counted from
# the column the text starts at.
func expandLead(line as string, col as int) {
    if (not strings.contains($line, "\t")) {
        return $line;
    }
    def body as string init strings.trimLeftSet($line, " \t");
    def at as int init $col;
    for (def ch in strings.chars($line[..len($line) - len($body)])) {
        if ($ch == "\t") {
            $at = $at + 4 - $at % 4;
        } else {
            $at = $at + 1;
        }
    }
    return strings.replicate(" ", $at - $col) + $body;
}

# A line from a column on, with its tabs as written; one the column splits
# becomes the spaces left of it.
func fromColumn(raw as string, col as int) {
    if (not strings.contains($raw, "\t")) {
        return $raw[$col..];
    }
    def at as int init 0;
    def n as int init 0;
    for (def ch in strings.chars($raw)) {
        if ($at >= $col) {
            break;
        }
        $n = $n + 1;
        if ($ch == "\t") {
            $at = $at + 4 - $at % 4;
        } else {
            $at = $at + 1;
        }
    }
    return strings.replicate(" ", $at - $col) + $raw[$n..];
}

# A fence's content line, less the containers' prefixes and up to `width`
# columns of the opener's own indentation.
func contentLine(raw as string, place as Place, width as int) {
    if ($place.rest == "") {
        return "";
    }
    return fromColumn($raw, $place.col + math.min(indentOf($place.rest), $width));
}

# A line without the `>` of a block quote and the space after it.
func quoteCut(rest as string, col as int) {
    def ind as int init indentOf($rest);
    if ($ind > 3 or not strings.startsWith($rest[$ind..], ">")) {
        return Cut{ok: false, rest: $rest, col: $col};
    }
    return spaceCut($rest[$ind + 1..], $col + $ind + 1);
}

# What follows a marker, less one space.
func spaceCut(after as string, col as int) {
    def rest as string init expandLead($after, $col);
    if (strings.startsWith($rest, " ")) {
        return Cut{ok: true, rest: $rest[1..], col: $col + 1};
    }
    return Cut{ok: true, rest: $rest, col: $col};
}

# The list marker a line starts with.
func markerOf(rest as string, col as int) {
    def out as Marker init Marker{ok: false, offset: 0, rest: "", interrupts: false};
    def ind as int init indentOf($rest);
    def m as regex.Match init regex.find('^(?:[-*+]|([0-9]{1,9})[.)])(?:[ \t]|$)', $rest[$ind..]);
    if ($ind > 3 or $m.start != 0) {
        return $out;
    }
    $out.ok = true;
    def size as int init 1;
    if ($m.groups[0] != "") {
        $size = len($m.groups[0]) + 1;
    }
    def after as string init expandLead($rest[$ind + $size..], $col + $ind + $size);
    if (isBlank($after)) {
        $out.offset = $ind + $size + 1;
        return $out;
    }
    $out.interrupts = $m.groups[0] == "" or convert.toInt($m.groups[0]) == 1;
    # Five spaces or more: indented code, one space after the marker.
    def gap as int init indentOf($after);
    if ($gap >= 5) {
        $gap = 1;
    }
    $out.offset = $ind + $size + $gap;
    $out.rest = $after[$gap..];
    return $out;
}

# The CommonMark type, 1 to 7, of the HTML block a line opens, or 0.
func htmlType(t as string) {
    if (regex.matches('(?i)^<(?:script|pre|style|textarea)(?:[\s>]|$)', $t)) {
        return 1;
    }
    if (strings.startsWith($t, "<!--")) {
        return 2;
    }
    if (strings.startsWith($t, "<?")) {
        return 3;
    }
    if (regex.matches('^<![A-Za-z]', $t)) {
        return 4;
    }
    if (strings.startsWith($t, "<![CDATA[")) {
        return 5;
    }
    if (regex.matches(HTML_KNOWN, $t)) {
        return 6;
    }
    if (regex.matches(HTML_ALONE, $t)) {
        return 7;
    }
    return 0;
}

# Whether a line ends an HTML block of types 1 to 5; the others end at a blank
# line.
func endsHtml(kind as int, line as string) {
    match ($kind) {
        when 1 { return regex.matches('(?i)</(?:script|pre|style|textarea)>', $line); }
        when 2 { return strings.contains($line, "-->"); }
        when 3 { return strings.contains($line, "?>"); }
        when 4 { return strings.contains($line, ">"); }
        when 5 { return strings.contains($line, "]]>"); }
        else { return false; }
    }
}

func isRule(t as string) {
    return regex.matches('^(?:(?:-[ \t]*){3,}|(?:\*[ \t]*){3,}|(?:_[ \t]*){3,})$', $t);
}

# How many cells a table row has.
func cellCount(row as string) {
    def t as string init strings.trim(regex.replace('\\.', $row, "x"));
    return strings.count(strings.trimSuffix(strings.trimPrefix($t, "|"), "|"), "|") + 1;
}

# Whether `row` is the delimiter row that makes the line above it a table's
# header.
func isDelimiter(header as string, row as string) {
    return (strings.contains($header, "|") or strings.contains($row, "|")) and
        regex.matches('^\|?[ \t]*:?-+:?[ \t]*(?:\|[ \t]*:?-+:?[ \t]*)*\|?[ \t]*$', $row) and
        cellCount($header) == cellCount($row);
}

/**
 * A link label as references are matched by: lower case, each run of white
 * space one space.
 * @param label {string} the text between the brackets
 * @return {string} the key in `Blocks.labels`
 */
export func labelKey(label as string) as string {
    return strings.lower(strings.trim(regex.replace('\s+', $label, " ")));
}

# The definitions at the start of a paragraph. `[^x]:` is a footnote.
func definitionsIn(text as string) {
    def out as Definitions;
    def rest as string init $text;
    while (strings.startsWith($rest, "[") and not strings.startsWith($rest, "[^")) {
        def m as regex.Match init regex.find(DEFINITION, $rest);
        if ($m.start != 0 or strings.trim($m.groups[0]) == "") {
            break;
        }
        $out.labels[] = labelKey($m.groups[0]);
        $out.lines = $out.lines + strings.count($m.text, "\n");
        $rest = $rest[$m.end..];
        if ($rest == "" and not strings.endsWith($m.text, "\n")) {
            $out.lines = $out.lines + 1;
        }
    }
    return $out;
}

# A fence as it ends on line `last`, its content joined.
func ended(open as Fence, body as list of string, last as int, closed as bool) {
    def out as Fence init $open;
    $out.last = $last;
    $out.closed = $closed;
    if (len($body) > 0) {
        $out.body = strings.join($body, "\n") + "\n";
    }
    return $out;
}

# What a line that replaces a fence starts with, from what stands in front of
# the fence: block quote marks stay, a list marker becomes the indentation of
# its item.
func continued(lead as string) {
    return regex.replace('[^ \t>]', regex.replace('\[\^[^\]\s]+\]: ?', $lead, "    "), " ");
}

# The open containers a line continues: how many of them, and the line without
# their prefixes.
func continuedBy(boxes as list of Box, raw as string, line as int) {
    def out as Place init Place{count: 0, rest: expandLead($raw, 0), col: 0};
    for (def box in $boxes) {
        if ($box.kind == "quote") {
            def cut as Cut init quoteCut($out.rest, $out.col);
            if (not $cut.ok) {
                return $out;
            }
            $out.rest = $cut.rest;
            $out.col = $cut.col;
        } elseif (isBlank($out.rest)) {
            # An item that starts with a blank line ends at a second one.
            if ($box.bare == $line - 1 and $box.bare >= 0 and $out.count == len($boxes) - 1) {
                return $out;
            }
            $out.rest = "";
        } elseif (indentOf($out.rest) >= $box.offset) {
            $out.rest = $out.rest[$box.offset..];
            $out.col = $out.col + $box.offset;
        } else {
            return $out;
        }
        $out.count = $out.count + 1;
    }
    return $out;
}

# The leaf a line opens whatever is above it, or "". `t` has no indentation.
func leafOf(t as string, paragraph as bool) {
    if (regex.matches('^#{1,6}(?:[ \t]|$)', $t)) {
        return "heading";
    }
    if (openerOf($t).size > 0) {
        return "fence";
    }
    def html as int init htmlType($t);
    if ($html > 0 and not ($html == 7 and $paragraph)) {
        return "html";
    }
    return "";
}

# What a line makes of the open paragraph above it, the lines from `first` on:
# "underline" for a heading, "table" for a table's header, or "".
func turnOf(texts as list of string, first as int, line as int, t as string) {
    if (regex.matches('^(?:=+|-+)[ \t]*$', $t) and
        $first + definitionsIn(strings.join($texts[$first..$line], "\n")).lines < $line) {
        return "underline";
    }
    if (isDelimiter($texts[$line - 1], $t)) {
        return "table";
    }
    return "";
}

# The container a line opens, of kind "" when it opens none. `free` says that
# any list item may start here, not only one that can interrupt a paragraph, and
# `term` that a definition may.
func boxOf(place as Place, line as int, free as bool, term as bool) {
    def out as Opened init Opened{
        box: Box{kind: "", offset: 0, bare: -1},
        rest: $place.rest,
        col: $place.col
    };
    def ind as int init indentOf($place.rest);
    def t as string init $place.rest[$ind..];
    def cut as Cut init quoteCut($place.rest, $place.col);
    if ($cut.ok) {
        $out.box.kind = "quote";
        $out.rest = $cut.rest;
        $out.col = $cut.col;
        return $out;
    }
    def note as regex.Match init regex.find('^\[\^[^\]\s]+\]:', $t);
    if ($note.start == 0) {
        $cut = spaceCut($t[$note.end..], $place.col + $ind + $note.end);
        $out.box.kind = "note";
        $out.box.offset = $ind + 4;
        $out.rest = $cut.rest;
        $out.col = $cut.col;
        return $out;
    }
    def item as Marker init markerOf($place.rest, $place.col);
    if ($item.ok and ($free or $item.interrupts)) {
        $out.box.kind = "item";
        $out.box.offset = $item.offset;
        $out.rest = $item.rest;
        $out.col = $place.col + $item.offset;
        if ($item.rest == "") {
            $out.box.bare = $line;
        }
        return $out;
    }
    if ($term and $ind == 0 and regex.matches('^:(?:[ \t]|$)', $t)) {
        def after as string init expandLead($t[1..], $place.col + 1);
        def gap as int init math.min(indentOf($after), 4);
        $out.box.kind = "desc";
        $out.box.offset = 1 + math.max($gap, 1);
        $out.rest = $after[$gap..];
        $out.col = $place.col + $out.box.offset;
    }
    return $out;
}

# Whether a line that opens nothing goes on with the paragraph above it: past
# the containers it does not continue too, except out of a definition.
func isLazy(boxes as list of Box, count as int) {
    for (def box in $boxes[$count..]) {
        if ($box.kind == "desc") {
            return false;
        }
    }
    return true;
}

# A fence opened on a line, `text` being the line from the fence on.
func fenceAt(raw as string, rest as string, text as string, line as int, boxes as list of Box) {
    def out as Fence init openerOf($rest);
    $out.first = $line;
    $out.lead = $raw[..len($raw) - len($text)];
    $out.indent = continued($out.lead);
    for (def box in $boxes) {
        $out.quoted = $out.quoted or $box.kind == "quote";
    }
    return $out;
}

# Where the paragraphs that start with `[` hold link reference definitions: the
# lines are marked and the labels collected.
func withDefinitions(blocks as Blocks, texts as list of string, bracketed as list of int) {
    def out as Blocks init $blocks;
    for (def at in $bracketed) {
        if ($out.kinds[$at] != "text") {
            continue;
        }
        def stop as int init blockEnd($out, $at);
        def found as Definitions init definitionsIn(strings.join($texts[$at..$stop], "\n"));
        for (def k in $at..$stop) {
            if ($k < $at + $found.lines) {
                $out.kinds[$k] = "definition";
                $out.starts[$k] = $k;
            } else {
                $out.starts[$k] = $at + $found.lines;
            }
        }
        for (def label in $found.labels) {
            $out.labels[$label] = true;
        }
    }
    return $out;
}

/**
 * What every line of a chapter is, read in one pass.
 *
 * Block quotes, list items, definitions and footnotes are followed, so code in
 * one is code, and a fence ends with the block that holds it.
 * @param content {string} the chapter's Markdown
 * @return {Blocks} the lines' kinds and the fences
 * @throws {Error} kind "limit" for quotes and lists nested over 100 deep
 */
export func blocksIn(content as string) as Blocks { # lint-disable: L201
    def out as Blocks;
    def lines as list of string init strings.split($content, "\n");
    # Each line without its containers' prefixes, where it is prose.
    def texts as list of string;
    for (def line in $lines) {
        $out.kinds[] = "";
        $out.starts[] = -1;
        $texts[] = "";
    }
    # The open containers; the open leaf, "" or the kind of its lines ("table"
    # for a table's); its first line; an HTML block's type; the open fence.
    def boxes as list of Box;
    def leaf as string init "";
    def first as int init 0;
    def html as int init 0;
    def open as Fence init NO_FENCE;
    def body as list of string;
    def bracketed as list of int;
    for (def i in 0..len($lines)) {
        def raw as string init chomp($lines[$i]);
        # Most lines are plain prose outside any container.
        if (len($boxes) == 0 and ($leaf == "" or $leaf == "text") and $raw != "" and
            not strings.contains(STARTERS, $raw[..1])) {
            if ($leaf == "") {
                $leaf = "text";
                $first = $i;
            }
            $out.kinds[$i] = "text";
            $out.starts[$i] = $first;
            $texts[$i] = $raw;
            continue;
        }
        def place as Place init continuedBy($boxes, $raw, $i);
        def inside as bool init $place.count == len($boxes);
        def blank as bool init isBlank($place.rest);
        # A leaf that takes the line as it is, or ends with its container.
        if ($leaf == "fence" and not $inside) {
            $out.fences[] = ended($open, $body, $i - 1, false);
            $leaf = "";
        }
        if ($leaf == "fence") {
            $out.kinds[$i] = "fence";
            $out.starts[$i] = $first;
            if (strings.contains($raw, $open.mark) and closes($place.rest, $open)) {
                $out.fences[] = ended($open, $body, $i, true);
                $leaf = "";
                continue;
            }
            $body[] = contentLine($raw, $place, $open.width);
            continue;
        }
        if (($leaf == "html" and $inside and not ($blank and $html >= 6)) or
            ($leaf == "code" and $inside and ($blank or indentOf($place.rest) >= 4))) {
            if (not $blank) {
                $out.kinds[$i] = $leaf;
                $out.starts[$i] = $first;
            }
            if ($leaf == "html" and endsHtml($html, $place.rest)) {
                $leaf = "";
            }
            continue;
        }
        # What the line opens: containers, then at most one leaf, `kind`.
        def depth as int init $place.count;
        def paragraph as bool init $leaf == "text";
        def sibling as string init "";
        if (not $inside) {
            $sibling = $boxes[$depth].kind;
        }
        def started as bool init false;
        def kind as string init "";
        while (not $blank) {
            def ind as int init indentOf($place.rest);
            if ($ind >= 4 and not $paragraph) {
                $kind = "code";
            }
            if ($ind >= 4) {
                break;
            }
            def t as string init $place.rest[$ind..];
            $kind = leafOf($t, $paragraph);
            if ($kind == "" and $paragraph and $inside) {
                $kind = turnOf($texts, $first, $i, $t);
            }
            if ($kind == "" and isRule($t)) {
                $kind = "rule";
            }
            if ($kind != "") {
                break;
            }
            def opened as Opened init boxOf(
                $place,
                $i,
                not $paragraph or $sibling == "item",
                ($paragraph and $inside) or $sibling == "desc");
            if ($opened.box.kind == "") {
                break;
            }
            if ($opened.box.kind == "desc" and $paragraph and $inside) {
                # The line above is the term, a block of its own.
                $out.starts[$i - 1] = $i - 1;
            }
            $boxes = $boxes[..$depth];
            $boxes[] = $opened.box;
            $depth = $depth + 1;
            if ($depth > MAX_NESTING) {
                limit("line " + convert.toString($i + 1) + ": block quotes and lists nest over " +
                    convert.toString(MAX_NESTING) + " deep");
            }
            $place.rest = $opened.rest;
            $place.col = $opened.col;
            $blank = isBlank($place.rest);
            $started = true;
            $paragraph = false;
            $sibling = "";
        }
        if ($blank) {
            $boxes = $boxes[..$depth];
            $leaf = "";
            continue;
        }
        $texts[$i] = strings.trimLeftSet($place.rest, " \t");
        $out.starts[$i] = $i;
        if ($kind == "") {
            $out.kinds[$i] = "text";
            if ($leaf == "table" and $inside and not $started) {
                continue;
            }
            if ($paragraph and isLazy($boxes, $place.count)) {
                $out.starts[$i] = $first;
                continue;
            }
            $boxes = $boxes[..$depth];
            $leaf = "text";
            $first = $i;
            if (strings.startsWith($texts[$i], "[")) {
                $bracketed[] = $i;
            }
            continue;
        }
        $boxes = $boxes[..$depth];
        if ($kind == "underline") {
            $first = $first +
                definitionsIn(strings.join($texts[$first..$i], "\n")).lines;
            for (def k in $first..$i + 1) {
                $out.kinds[$k] = "heading";
                $out.starts[$k] = $first;
            }
            $leaf = "";
            continue;
        }
        if ($kind == "table") {
            $out.kinds[$i] = "text";
            $out.starts[$i - 1] = $i - 1;
            $leaf = "table";
            continue;
        }
        $first = $i;
        $out.kinds[$i] = $kind;
        $leaf = "";
        if ($kind == "code") {
            $leaf = "code";
        } elseif ($kind == "html") {
            $html = htmlType($texts[$i]);
            if (not endsHtml($html, $place.rest)) {
                $leaf = "html";
            }
        } elseif ($kind == "fence") {
            $leaf = "fence";
            $body = [];
            $open = fenceAt($raw, $place.rest, $texts[$i], $i, $boxes);
        }
    }
    if ($leaf == "fence") {
        $out.fences[] = ended($open, $body, len($lines) - 1, false);
    }
    return withDefinitions($out, $texts, $bracketed);
}

/**
 * Every fenced code block in a chapter, in order.
 *
 * A fence runs to the first line that closes it, so a shorter fence inside a
 * longer one is content. One that is never closed runs to the end of the list
 * item or block quote it is in, or of the chapter.
 * @param content {string} the chapter's Markdown
 * @return {list of Fence} the fences
 */
export func fencesIn(content as string) as list of Fence {
    if (not strings.contains($content, "```") and not strings.contains($content, "~~~")) {
        return [];
    }
    return blocksIn($content).fences;
}

/**
 * Which lines of a chapter are code, a fence's own lines and indented code
 * included: the lines a plugin that rewrites prose leaves alone.
 * @param content {string} the chapter's Markdown
 * @return {list of bool} one per line of `strings.split(content, "\n")`
 */
export func fencedLines(content as string) as list of bool {
    def out as list of bool;
    for (def kind in blocksIn($content).kinds) {
        $out[] = $kind == "fence" or $kind == "code";
    }
    return $out;
}

# --- code spans -------------------------------------------------------

/**
 * One inline code span: offsets into the text it was found in.
 * @field first {int} its first backtick
 * @field last {int} just past its last backtick
 * @field size {int} how many backticks open it, and close it
 */
export def struct Span {
    first as int,
    last as int,
    size as int
};

/**
 * The code spans in one block's text, as CommonMark reads them: a run of
 * backticks is closed by the next run of the same length, and a backslash in
 * front of an opening one escapes it.
 * @param text {string} a paragraph, its lines joined by newlines
 * @return {list of Span} the spans, in order
 */
export func codeSpans(text as string) as list of Span {
    def out as list of Span;
    if (not strings.contains($text, "`")) {
        return $out;
    }
    def runs as list of regex.Match init regex.findAll('(\\*)(`+)', $text);
    def sizes as list of int;
    for (def run in $runs) {
        $sizes[] = len($run.groups[1]);
    }
    # The run lengths nothing further on closes, so each is looked for once.
    def unclosed as map of int to bool;
    def k as int init 0;
    while ($k < len($runs)) {
        def size as int init $sizes[$k];
        def at as int init $runs[$k].end - $size;
        if (len($runs[$k].groups[0]) % 2 == 1) {
            $at = $at + 1;
            $size = $size - 1;
        }
        if ($size == 0 or maps.has($unclosed, $size)) {
            $k = $k + 1;
            continue;
        }
        def j as int init $k + 1;
        while ($j < len($runs) and $sizes[$j] != $size) {
            $j = $j + 1;
        }
        if ($j == len($runs)) {
            $unclosed[$size] = true;
            $k = $k + 1;
            continue;
        }
        $out[] = Span{first: $at, last: $runs[$j].end, size: $size};
        $k = $j + 1;
    }
    return $out;
}

/**
 * A chapter's lines with every inline code span overwritten by `~`, which is
 * no word, bracket or shortcode. A line keeps its length, so an offset into
 * one is an offset into the chapter's own line.
 * @param lines {list of string} `strings.split(content, "\n")`
 * @param blocks {Blocks} what `blocksIn` read from the same content
 * @return {list of string} the lines
 */
export func withoutCodeSpans(lines as list of string, blocks as Blocks) as list of string {
    def out as list of string;
    def i as int init 0;
    while ($i < len($lines)) {
        def stop as int init blockEnd($blocks, $i);
        def ticks as bool init false;
        for (def k in $i..$stop) {
            $ticks = $ticks or strings.contains($lines[$k], "`");
        }
        def kind as string init $blocks.kinds[$i];
        if (not $ticks or ($kind != "text" and $kind != "heading")) {
            for (def k in $i..$stop) {
                $out[] = $lines[$k];
            }
            $i = $stop;
            continue;
        }
        def text as string init strings.join($lines[$i..$stop], "\n");
        def parts as list of string;
        def at as int init 0;
        for (def span in codeSpans($text)) {
            $parts[] = $text[$at..$span.first];
            $parts[] = blanked($text[$span.first..$span.last]);
            $at = $span.last;
        }
        $parts[] = $text[$at..];
        for (def line in strings.split(strings.join($parts, ""), "\n")) {
            $out[] = $line;
        }
        $i = $stop;
    }
    return $out;
}

/**
 * Where the leaf block that starts on a line ends.
 * @param blocks {Blocks} what `blocksIn` read
 * @param first {int} the block's first line, or a blank one
 * @return {int} the line after its last
 */
export func blockEnd(blocks as Blocks, first as int) as int {
    def stop as int init $first + 1;
    while ($blocks.starts[$first] >= 0 and $stop < len($blocks.starts) and
        $blocks.starts[$stop] == $blocks.starts[$first]) {
        $stop = $stop + 1;
    }
    return $stop;
}

/**
 * Text overwritten by `~`, its line breaks kept.
 * @param text {string} the text
 * @return {string} as many characters
 */
export func blanked(text as string) as string {
    return regex.replace('[^\n]', $text, "~");
}

# --- generated files and names ----------------------------------------

/**
 * The directory under `book.src` that generated files are treated as lying in:
 * `_generated`.
 * @return {string} the name
 */
export func generatedName() as string {
    return GENERATED;
}

/**
 * A chapter's link to a file a plugin generated: relative to the chapter, into
 * `_generated/PLUGIN/`.
 * @param chapter {string} the chapter's `src`
 * @param plugin {string} the plugin's table name, `plugin.name`
 * @param file {string} the file's name in `plugin.files`
 * @return {string} the link, such as `../_generated/mermaid/ab12.svg`
 */
export func generatedLink(chapter as string, plugin as string, file as string) as string {
    def up as string init strings.replicate("../", strings.count($chapter, "/"));
    return $up + GENERATED + "/" + $plugin + "/" + $file;
}

/**
 * A name made from content: the first hex digits of the sha256 of the parts,
 * one per line. Put in everything that changes the file and nothing else, and a
 * rebuild writes the same names.
 * @param parts {list of string} what the file depends on
 * @param digits {int} how many hex digits, 1 to 64
 * @return {string} the name
 * @throws {Error} kind "plugin" for a digit count out of range
 */
export func contentName(parts as list of string, digits as int) as string {
    if ($digits < 1 or $digits > 64) {
        fail("a content name has 1 to 64 hex digits");
    }
    def digest as string init encoding.toText(
        "hex",
        hash.compute("sha256", encoding.encode("utf-8", strings.join($parts, "\n"))));
    return $digest[..$digits];
}

# --- other programs ---------------------------------------------------

/**
 * What running a program gave.
 * @field started {bool} whether it could be started at all
 * @field exitCode {int} its status, -1 when it did not start
 * @field stdout {string} what it wrote to stdout
 * @field stderr {string} what it wrote to stderr
 * @field message {string} "" on success; otherwise its first message line,
 *   from stderr or else stdout, or why it could not start, or `exited N`
 */
export def struct Ran {
    started as bool,
    exitCode as int,
    stdout as string,
    stderr as string,
    message as string
};

/**
 * The first line of a message that has anything on it, trimmed.
 * @param text {string} a program's output
 * @return {string} the line, or ""
 */
export func firstLine(text as string) as string {
    for (def line in strings.split($text, "\n")) {
        if (strings.trim($line) != "") {
            return strings.trim($line);
        }
    }
    return "";
}

# How long a program may run, in seconds, and the most a setting may ask for.
def const PROGRAM_SECONDS as int init 60;
def const MAX_SECONDS as int init 86400;

/**
 * The `timeoutSec` setting: how long one run of a program may take.
 * @param req {json.Value} the decoded request
 * @return {int} seconds, 60 when it is not set or 0
 * @throws {Error} kind "plugin" for a value that is no whole number from 0 to
 *   86400
 */
export func settingTimeout(req as json.Value) as int {
    def seconds as int init settingInt($req, "timeoutSec", 0);
    if ($seconds < 0 or $seconds > MAX_SECONDS) {
        fail("setting `timeoutSec` must be 0 to " + convert.toString(MAX_SECONDS));
    }
    if ($seconds == 0) {
        return PROGRAM_SECONDS;
    }
    return $seconds;
}

/**
 * Run a program with text on stdin, for at most 60 seconds: `runWithin` with
 * its usual deadline.
 * @param argv {list of string} the program and its arguments
 * @param input {string} what goes on its stdin
 * @return {Ran} what happened
 * @throws {Error} as `runWithin`
 */
export func runProgram(argv as list of string, input as string) as Ran {
    return runWithin($argv, $input, PROGRAM_SECONDS);
}

/**
 * Run a program with text on stdin. One that cannot start, or that fails, is a
 * `Ran` whose `message` says so. One still running at the deadline is killed
 * with every process it started.
 * @param argv {list of string} the program and its arguments
 * @param input {string} what goes on its stdin
 * @param seconds {int} how long it may take
 * @return {Ran} what happened
 * @throws {Error} kind "timeout" at the deadline, "cancelled" when the task
 *   running it is cancelled
 */
export func runWithin(argv as list of string, input as string, seconds as int) as Ran {
    def out as Ran init Ran{started: false, exitCode: -1, stdout: "", stderr: "", message: ""};
    def child as os.Process;
    try {
        $child = os.spawn(
            $argv,
            os.SpawnOptions{input: encoding.encode("utf-8", $input), group: true});
    } catch (e) {
        $out.message = $e.message;
        return $out;
    }
    def result as os.Result;
    try {
        $result = os.waitTimeout($child, $seconds * 1000);
    } catch (e) {
        killed($child);
        if ($e.kind == "timeout") {
            throw Error{
                kind: "timeout",
                message: $argv[0] + " did not finish within " + convert.toString($seconds) + " s",
                file: "",
                line: 0,
                col: 0
            };
        }
        if ($e.kind == "cancelled") {
            throw $e;
        }
        $out.message = $e.message;
        return $out;
    }
    os.release($child);
    $out.started = true;
    $out.exitCode = $result.exitCode;
    $out.stdout = $result.stdout;
    $out.stderr = $result.stderr;
    if ($result.exitCode != 0) {
        $out.message = firstLine($result.stderr);
        if ($out.message == "") {
            $out.message = firstLine($result.stdout);
        }
        if ($out.message == "") {
            $out.message = "exited " + convert.toString($result.exitCode);
        }
    }
    return $out;
}

# killed stops a program and what it started, and lets go of it. A process that
# left the group can keep the output open, so the wait is bounded too.
func killed(child as os.Process) {
    try {
        os.signal($child, "kill");
        os.waitTimeout($child, 2000);
        os.release($child);
    } catch (e) {
        # nothing more to do for it; the caller reports why it was stopped
        return;
    }
}

/**
 * The message for a program that is not there: what to install, or which
 * setting points at it.
 * @param program {string} the command that was tried
 * @param why {string} what running it said
 * @param install {string} the package or command to install
 * @param setting {string} the setting that names the program's path
 * @return {string} the message
 */
export func missingProgram(
    program as string,
    why as string,
    install as string,
    setting as string) as string {
    return "cannot run " + $program + " (" + $why + "); install " + $install + ", or set `" +
        $setting + "` to where it is";
}

/**
 * The first executable of a name on `PATH`.
 * @param command {string} a bare command name
 * @return {string} its path, or "" when there is none
 */
export func onPath(command as string) as string {
    def raw as string init os.getEnv("PATH");
    if ($raw == "") {
        return "";
    }
    for (def dir in strings.split($raw, ":")) {
        if ($dir == "") {
            continue;
        }
        def candidate as string init path.join($dir, $command);
        if (not fs.isFile($candidate)) {
            continue;
        }
        if (fs.stat($candidate).mode & 0o111 == 0) {
            continue;
        }
        return $candidate;
    }
    return "";
}
