# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <jennifer@mplx.dev>
# pragma-jennifer-version: >=0.31.0

/**
 * The first use of a glossary term on a page, linked to its definition.
 *
 * A preprocessor. The terms are the headings of the glossary chapter, so the
 * list maintains itself: a definition added there starts being linked on the
 * next build, and one renamed stops. An optional terms file adds the words that
 * are not headings - a plural, an abbreviation, the spelling everybody actually
 * writes.
 *
 * Only the **first** occurrence on a page is linked. A term linked at every
 * mention is a page of blue text, and the second link is never the one a reader
 * follows.
 *
 * What is never touched: the glossary chapter itself, headings, code, HTML
 * blocks, bare URLs, link definitions, and anything already inside a link. A term
 * inside a code span is usually the thing rather than the word for the thing.
 * @module glossary
 * @author mplx <jennifer@mplx.dev>
 * @license LGPL-3.0-only
 */
use fs;
use path;
use json;
use toml;
use strings;
use convert;
use lists;
use maps;
use regex;
import "markdown.j" as markdown;
import "doctree.j" as doctree;
import "./pluginkit.j" as kit;

def const SETTINGS as list of string init ["chapter", "depth", "terms"];

# The characters a slug keeps, and the rule around them: this mirrors Grimoire's
# own `util.slugify`, because the anchor has to be the one Grimoire wrote into
# the page. Diacritics folded, lowercased, whitespace to a dash, everything else
# dropped rather than turned into a separator.
def const SLUG_KEEP as string init "abcdefghijklmnopqrstuvwxyz0123456789-_";
def const ASCII_MAX as int init 127;

# A character that can be part of a word. A term matches only when what is
# around it is not one of these, so "index" does not match inside "indexed".
def const WORD as string init "abcdefghijklmnopqrstuvwxyz0123456789_ABCDEFGHIJKLMNOPQRSTUVWXYZ";

/**
 * One glossary entry: the word to look for, and where its definition is.
 * @field word {string} the term, as it is written in the glossary
 * @field anchor {string} the fragment its definition lives at
 */
export def struct Term {
    word as string,
    anchor as string
};

/**
 * A heading's anchor, the way Grimoire writes it.
 * @param text {string} the heading text
 * @return {string} the fragment, without the `#`
 */
export func slugify(text as string) as string {
    def lowered as string init strings.lower(strings.fold($text));
    def out as list of string;
    for (def ch in strings.chars($lowered)) {
        if ($ch == " " or $ch == "\t" or $ch == "\n" or $ch == "\r") {
            $out[] = "-";
        } elseif (strings.contains(SLUG_KEEP, $ch)) {
            $out[] = $ch;
        } elseif (convert.toCodepoint($ch) > ASCII_MAX) {
            $out[] = $ch;
        }
    }
    if (len($out) == 0) {
        return "section";
    }
    return strings.join($out, "");
}

/**
 * The terms a glossary chapter defines: its headings at one depth.
 *
 * The chapter is read by the parser Grimoire renders it with, and the anchors
 * are given out the way Grimoire does: `{#name}` names one, any other heading
 * takes its slug, with `-1`, `-2` ... until it is free on the page. So a term is
 * the heading's text without its markup, and code is not a definition.
 * @param content {string} the glossary chapter, as Markdown
 * @param depth {int} the heading level the definitions sit at
 * @return {list of Term} the terms, in the order the chapter defines them
 */
export func termsIn(content as string, depth as int) as list of Term {
    def headings as list of doctree.Node;
    # The anchors taken: first the ones headings name, wherever they stand.
    def used as map of string to bool;
    for (def node in doctree.children(markdown.parse($content))) {
        if (doctree.typeOf($node) == "heading") {
            $headings[] = $node;
            if (nameOf($node) != "") {
                $used[slugify(nameOf($node))] = true;
            }
        }
    }
    def out as list of Term;
    for (def node in $headings) {
        def text as string init strings.trim(regex.replace('\s+', doctree.text($node), " "));
        def anchor as string init slugify(nameOf($node));
        if (nameOf($node) == "") {
            def base as string init slugify($text);
            $anchor = $base;
            def n as int init 1;
            while (maps.has($used, $anchor)) {
                $anchor = $base + "-" + convert.toString($n);
                $n = $n + 1;
            }
            $used[$anchor] = true;
        }
        if (doctree.level($node) == $depth and $text != "") {
            $out[] = Term{word: $text, anchor: $anchor};
        }
    }
    return $out;
}

# The anchor a heading names for itself, or "".
func nameOf(heading as doctree.Node) {
    return strings.trim(doctree.attr($heading, "id"));
}

/**
 * The extra terms a terms file names.
 *
 * A file of alias to term: `"outlines" = "outline"` links the plural to the
 * definition of the singular. A value that is empty means the alias is itself a
 * heading, which is the case for a term whose spelling only differs in case.
 * @param file {string} the path to the TOML file
 * @param defined {list of Term} the terms the chapter defines
 * @return {list of Term} the aliases, with the anchors they resolve to
 * @throws {Error} kind "plugin" when the file is missing, `terms` in it is not a
 *   table of strings, or an alias names an unknown term
 */
export func aliasesIn(file as string, defined as list of Term) as list of Term {
    def out as list of Term;
    if (not fs.isFile($file)) {
        kit.fail("terms file not found: " + $file);
    }
    def anchors as map of string to string;
    for (def term in $defined) {
        $anchors[strings.lower($term.word)] = $term.anchor;
    }
    def doc as toml.Value init toml.decode(fs.readString($file));
    if (not toml.has($doc, "/terms")) {
        return $out;
    }
    if (toml.typeOf($doc, "/terms") != "map") {
        kit.fail($file + ": `terms` must be a table");
    }
    # Sorted rather than taken in the order the file lists them: two terms of the
    # same length are matched in the order they arrive here, and a build says the
    # same thing twice only if that order is decided rather than inherited.
    for (def alias in lists.sort(toml.keys($doc, "/terms"))) {
        def at as string init "/terms/" + kit.pointerKey($alias);
        if (toml.typeOf($doc, $at) != "string") {
            kit.fail($file + ": the term of \"" + $alias + "\" must be a string");
        }
        def wanted as string init strings.lower(toml.asString($doc, $at));
        if ($wanted == "") {
            $wanted = strings.lower($alias);
        }
        if (not maps.has($anchors, $wanted)) {
            kit.fail("terms file: \"" + $alias + "\" points at \"" + $wanted +
                "\", which the glossary does not define");
        }
        $out[] = Term{word: $alias, anchor: $anchors[$wanted]};
    }
    return $out;
}

# The sort key: the negative length, because `lists.sortBy` sorts ascending by a
# key and what is wanted is longest first - "search index" matched before
# "index", so the shorter term does not eat the longer one's first word. The sort
# is stable, so terms of the same length stay in the order the glossary defines
# them.
func negativeLength(term as Term) {
    return 0 - len($term.word);
}

/**
 * The terms to look for, longest first.
 * @param chapter {list of Term} what the glossary chapter defines
 * @param extra {list of Term} what the terms file adds
 * @return {list of Term} all of them, in matching order
 */
export func ordered(chapter as list of Term, extra as list of Term) as list of Term {
    def all as list of Term init $chapter;
    for (def term in $extra) {
        $all[] = $term;
    }
    return lists.sortBy($all, negativeLength);
}

# --- finding a term in prose ---------------------------------------

# What a term is not looked for in, beside code and links: an HTML link with its
# text, a comment, a tag or autolink, and a bare URL.
def const ASIDE as string init '(?is)<a[\s>].*?</a\s*>|<!--.*?-->|<[a-z/!?][^>]*>' +
    '|[a-z][a-z0-9+.-]*://\S*';

# The longest link label, as CommonMark has it.
def const MAX_LABEL as int init 1000;

# A stretch of a text, from `first` up to `last`.
def struct Stretch {
    first as int,
    last as int
};

# The regions of a block's text a term must not be found in, overwritten to keep
# every position where it was: an existing link or image, and what ASIDE names.
# `bare` is the text with its code spans overwritten already, `labels` the ones
# the chapter defines links for. The result is as long as the text, so an index
# into it is an index into the text.
func masked(text as string, bare as string, labels as map of string to bool) {
    def out as list of string;
    def at as int init 0;
    if (strings.contains($bare, "[")) {
        for (def link in linksIn($text, $bare, $labels)) {
            $out[] = $bare[$at..$link.first];
            $out[] = kit.blanked($bare[$link.first..$link.last]);
            $at = $link.last;
        }
    }
    $out[] = $bare[$at..];
    def linkless as string init strings.join($out, "");
    if (not strings.contains($linkless, "<") and not strings.contains($linkless, "://")) {
        return $linkless;
    }
    $out = [];
    $at = 0;
    for (def m in regex.findAll(ASIDE, $linkless)) {
        $out[] = $linkless[$at..$m.start];
        $out[] = kit.blanked($m.text);
        $at = $m.end;
    }
    $out[] = $linkless[$at..];
    return strings.join($out, "");
}

# Where each `(` of a text is closed: the index of its `)`, or -1.
func closersIn(chars as list of string) {
    def out as list of int;
    # For an open "(", the open one around it; `top` is the innermost.
    def outer as map of int to int;
    def top as int init -1;
    for (def i in 0..len($chars)) {
        $out[] = -1;
        if ($chars[$i] == "(") {
            $outer[$i] = $top;
            $top = $i;
        } elseif ($chars[$i] == ")" and $top >= 0) {
            $out[$top] = $i;
            $top = $outer[$top];
        }
    }
    return $out;
}

# The outermost links and images of a text, in order: `[text](target)`,
# `[text][label]`, `[label][]` and `[label]` with the label defined, and
# footnote references.
func linksIn(text as string, bare as string, labels as map of string to bool) {
    def out as list of Stretch;
    def chars as list of string init strings.chars($bare);
    def closers as list of int init closersIn($chars);
    # For an open "[", the open one around it; `top` is the innermost.
    def outer as map of int to int;
    def top as int init -1;
    def i as int init 0;
    while ($i < len($chars)) {
        def ch as string init $chars[$i];
        if ($ch == "\\") {
            $i = $i + 2;
            continue;
        }
        if ($ch == "[") {
            $outer[$i] = $top;
            $top = $i;
        }
        if ($ch != "]" or $top < 0) {
            $i = $i + 1;
            continue;
        }
        def first as int init $top;
        $top = $outer[$top];
        def last as int init linkEnd(
            $text,
            $chars,
            $closers,
            Stretch{first: $first, last: $i},
            $labels);
        if ($last < 0) {
            $i = $i + 1;
            continue;
        }
        while (len($out) > 0 and $out[len($out) - 1].first > $first) {
            $out = $out[..len($out) - 1];
        }
        $out[] = Stretch{first: $first, last: $last};
        $i = $last;
    }
    return $out;
}

# Just past the link whose text stands in the brackets `at`, or -1 when they are
# only brackets.
func linkEnd(
    text as string,
    chars as list of string,
    closers as list of int,
    at as Stretch,
    labels as map of string to bool) {
    def next as int init $at.last + 1;
    if ($next < len($chars) and $chars[$next] == "(" and $closers[$next] >= 0) {
        return $closers[$next] + 1;
    }
    if ($next < len($chars) and $chars[$next] == "[") {
        def stop as int init strings.indexOf($text, "]", $next);
        if ($stop > $next + 1 and maps.has($labels, kit.labelKey($text[$next + 1..$stop]))) {
            return $stop + 1;
        }
        if ($stop == $next + 1) {
            $next = $stop + 1;
        }
    }
    if ($at.last - $at.first > MAX_LABEL) {
        return -1;
    }
    def label as string init $text[$at.first + 1..$at.last];
    if (strings.startsWith($label, "^") or maps.has($labels, kit.labelKey($label))) {
        return $next;
    }
    return -1;
}

# Whether the character at an index is one a word is made of. Out of range is
# not: the start and the end of a line are boundaries.
func wordAt(text as string, i as int) {
    if ($i < 0 or $i >= len($text)) {
        return false;
    }
    return strings.contains(WORD, $text[$i..$i + 1]);
}

/**
 * Where a term occurs in a line as a whole word, or -1.
 *
 * The search is case-insensitive and runs over the masked line, so a term inside
 * code or inside a link is not found. What is returned is an index into the line
 * itself. The line is read on its own: `link` knows the lines around one.
 * @param line {string} the line, as written
 * @param word {string} the term to look for
 * @return {int} the index of the first whole-word occurrence, or -1
 */
export func wordIndex(line as string, word as string) as int {
    def bare as list of string init kit.withoutCodeSpans(
        [$line],
        kit.Blocks{kinds: ["text"], starts: [0], fences: [], labels: {}});
    return wordIn(strings.lower(masked($line, $bare[0], {})), strings.lower($word));
}

# Where a word occurs in a masked line, both in lower case, or -1.
func wordIn(hay as string, needle as string) {
    if ($needle == "") {
        return -1;
    }
    def at as int init strings.indexOf($hay, $needle);
    while ($at >= 0) {
        if (not wordAt($hay, $at - 1) and not wordAt($hay, $at + len($needle))) {
            return $at;
        }
        $at = strings.indexOf($hay, $needle, $at + 1);
    }
    return -1;
}

# Path segments, empty ones dropped.
func segments(p as string) {
    def out as list of string;
    for (def part in strings.split(strings.replace($p, "\\", "/"), "/")) {
        if ($part == "" or $part == ".") {
            continue;
        }
        $out[] = $part;
    }
    return $out;
}

/**
 * The glossary chapter, as a link from another chapter.
 *
 * Both paths are given from the book's source root, and a link is written
 * relative to the chapter that holds it, so `guide/syntax.md` reaches the
 * glossary at `../glossary.md`.
 * @param src {string} the chapter the link is written in
 * @param chapter {string} the glossary chapter
 * @return {string} the path to write in the link
 */
export func linkTo(src as string, chapter as string) as string {
    def here as list of string init segments(path.dir($src));
    def there as list of string init segments($chapter);
    def same as int init 0;
    while ($same < len($here) and $same < len($there) - 1 and $here[$same] == $there[$same]) {
        $same = $same + 1;
    }
    def out as list of string;
    for (def i in $same..len($here)) {
        $out[] = "..";
    }
    for (def i in $same..len($there)) {
        $out[] = $there[$i];
    }
    return strings.join($out, "/");
}

# Each line of a chapter as terms are looked for in it: masked and in lower case,
# or "" for one that is not prose. A link in a heading would change the anchor
# Grimoire writes, and one in HTML would show as written.
func searchable(lines as list of string, blocks as kit.Blocks) {
    def out as list of string;
    def bare as list of string init kit.withoutCodeSpans($lines, $blocks);
    def i as int init 0;
    while ($i < len($lines)) {
        def stop as int init kit.blockEnd($blocks, $i);
        if ($blocks.kinds[$i] != "text") {
            for (def k in $i..$stop) {
                $out[] = "";
            }
            $i = $stop;
            continue;
        }
        def prose as string init masked(
            strings.join($lines[$i..$stop], "\n"),
            strings.join($bare[$i..$stop], "\n"),
            $blocks.labels);
        for (def line in strings.split(strings.lower($prose), "\n")) {
            $out[] = $line;
        }
        $i = $stop;
    }
    return $out;
}

/**
 * Link the first use of each term in one chapter.
 *
 * Terms are tried longest first, so "search index" is linked before "index" can
 * take its first word. Each definition is linked once: the second link to the
 * same place is never the one a reader follows.
 * @param content {string} the chapter, as Markdown
 * @param terms {list of Term} the terms to look for, longest first
 * @param target {string} the glossary chapter, as a path from this chapter
 * @return {string} the chapter, with the links in it
 */
export func link(content as string, terms as list of Term, target as string) as string {
    # Most chapters use few of the terms, and many none.
    def lowered as string init strings.lower($content);
    def present as list of Term;
    for (def term in $terms) {
        if ($term.word != "" and strings.contains($lowered, strings.lower($term.word))) {
            $present[] = $term;
        }
    }
    if (len($present) == 0) {
        return $content;
    }
    def lines as list of string init strings.split($content, "\n");
    def prose as list of string init searchable($lines, kit.blocksIn($content));
    def linked as map of string to int;
    for (def term in $present) {
        if (maps.has($linked, $term.anchor)) {
            continue;
        }
        def needle as string init strings.lower($term.word);
        for (def i in 0..len($lines)) {
            def at as int init wordIn($prose[$i], $needle);
            if ($at < 0) {
                continue;
            }
            def line as string init $lines[$i];
            def stop as int init $at + len($term.word);
            def written as string init "[" + $line[$at..$stop] + "](" + $target + "#" +
                $term.anchor + ")";
            $lines[$i] = $line[..$at] + $written + $line[$stop..];
            $prose[$i] = $prose[$i][..$at] + kit.blanked($written) + $prose[$i][$stop..];
            $linked[$term.anchor] = 1;
            break;
        }
    }
    return strings.join($lines, "\n");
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
    return kit.run("grimoire-glossary", reply, $request);
}

# The chapter that holds the definitions, as the settings name it.
func chapterOf(req as json.Value) {
    return kit.settingText($req, "chapter", "glossary.md");
}

# The reply: every chapter the terms reached, and nothing else.
func replyFor(req as json.Value) {
    kit.checkSettings($req, SETTINGS);
    def chapter as string init chapterOf($req);
    def depth as int init kit.settingInt($req, "depth", 2);
    if ($depth < 1 or $depth > 6) {
        kit.fail("setting `depth` must be 1 to 6");
    }
    def source as string init "";
    for (def i in 0..json.length($req, "/chapters")) {
        def at as string init "/chapters/" + convert.toString($i);
        if (json.asString($req, $at + "/src") == $chapter) {
            $source = json.asString($req, $at + "/content");
        }
    }
    if ($source == "") {
        kit.fail("no glossary chapter at " + $chapter + ": name one with `chapter`");
    }
    def defined as list of Term init termsIn($source, $depth);
    def extra as list of Term;
    if (kit.hasSetting($req, "terms")) {
        $extra = aliasesIn(kit.settingText($req, "terms", ""), $defined);
    }
    def terms as list of Term init ordered($defined, $extra);
    def replies as list of string;
    for (def i in 0..json.length($req, "/chapters")) {
        def at as string init "/chapters/" + convert.toString($i);
        def src as string init json.asString($req, $at + "/src");
        if ($src == $chapter) {
            continue;
        }
        def content as string init json.asString($req, $at + "/content");
        def out as string init link($content, $terms, linkTo($src, $chapter));
        if ($out != $content) {
            $replies[] = kit.chapterReply($src, $out);
        }
    }
    return kit.preprocessorReply($replies);
}
