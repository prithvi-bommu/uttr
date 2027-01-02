#!/usr/bin/env python3
"""Builds site/privacy.html from docs/PRIVACY.md, so the two never differ.

Handles only the Markdown that file uses: headings, paragraphs, "-" lists,
tables, bold, code and links.
"""
import html
import pathlib
import re

root = pathlib.Path(__file__).resolve().parent.parent


def slug(text):
    return re.sub(r"[^\w -]", "", text.lower()).replace(" ", "-")


def inline(text):
    parts = re.split(r"(`[^`]+`)", text)
    for i, part in enumerate(parts):
        if part.startswith("`") and part.endswith("`") and len(part) > 2:
            parts[i] = f"<code>{html.escape(part[1:-1])}</code>"
            continue
        part = html.escape(part, quote=False)
        part = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", part)
        parts[i] = re.sub(r"\[([^]]+)\]\(([^)\s]+)\)", r'<a href="\2">\1</a>', part)
    return "".join(parts)


def table(lines):
    rows = [[cell.strip() for cell in line.strip("|").split("|")] for line in lines]
    head, body = rows[0], rows[2:]
    out = "<table><thead><tr>" + "".join(f"<th>{inline(c)}</th>" for c in head) + "</tr></thead><tbody>"
    for row in body:
        cells = (f'<td data-label="{html.escape(h)}">{inline(c)}</td>' for h, c in zip(head, row, strict=True))
        out += "<tr>" + "".join(cells) + "</tr>"
    return out + "</tbody></table>"


def block(text):
    lines = text.splitlines()
    if heading := re.fullmatch(r"(#{1,3}) (.+)", text):
        level, title = len(heading[1]), heading[2]
        return f'<h{level} id="{slug(title)}">{inline(title)}</h{level}>'
    if all(line.startswith("- ") for line in lines):
        return "<ul>" + "".join(f"<li>{inline(line[2:])}</li>" for line in lines) + "</ul>"
    if all(line.startswith("|") for line in lines):
        return table(lines)
    if re.match(r"(#|>|\||```|[-*+] |\d+\. |!\[)", text):
        raise SystemExit(f"Scripts/privacy-page.py can't convert this yet:\n{text}")
    return f"<p>{inline(' '.join(lines))}</p>"


source = (root / "docs/PRIVACY.md").read_text(encoding="utf-8")
# The page has its own title, so the file's "# Privacy" line is left out.
blocks = [block(part) for part in re.split(r"\n\s*\n", source.strip()) if not part.startswith("# ")]
template = (root / "Scripts/privacy-page.html").read_text(encoding="utf-8")
(root / "site/privacy.html").write_text(template.replace("{{content}}", "\n".join(blocks)), encoding="utf-8")
