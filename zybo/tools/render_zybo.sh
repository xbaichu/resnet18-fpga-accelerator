#!/usr/bin/env bash
# bash render_zybo.sh bao_cao.tex output_dir generated_tikz_dir
set -eu
dest=$(realpath "$2")
source=$(realpath "$1")
cd "$3"
for i in *.tex; do
  name=${i%.tex}
  {
    echo '\documentclass[tikz,border=1pt]{standalone}\usepackage{fontspec}\setmainfont{Times New Roman}\setsansfont{Times New Roman}\usetikzlibrary{arrows.meta,calc,positioning}\newcommand{\chuhinh}{\fontsize{10}{11}\selectfont}\newcommand{\chunho}{\fontsize{9}{10}\selectfont}'
    awk '/^\\definecolor\{ink\}/,/^\\definecolor\{cut\}/; /^\\tikzset\{$/,/^  lab\/\.style/ {print; if (/^  lab\/\.style/) {print "}"; exit}}' "$source"
    echo '\begin{document}'
    cat "$i"
    echo '\end{document}'
  } > "$name.ltx"
  xelatex -halt-on-error -interaction=batchmode "$name.ltx" >/dev/null || { tail -18 "$name.log"; exit 1; }
  cp "$name.pdf" "$dest"
done
