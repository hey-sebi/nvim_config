#set par(justify: true)
#set table(inset: (x: 4pt, y: 3pt), stroke: 0.5pt + luma(170))
#show table: set text(size: 9pt)
#show table: set par(justify: false)
#show table.cell.where(y: 0): set text(weight: "bold")

// Allow long technical identifiers/code in table cells to wrap cleanly at dots, slashes, and underscores
#show table.cell: cell => {
  show raw.where(block: false): it => text(
    font: ("DejaVu Sans Mono", "Consolas", "Courier New"),
    size: 0.9em,
    it.text.replace(".", "." + sym.zws).replace("/", "/" + sym.zws).replace("_", "_" + sym.zws)
  )
  cell
}

// Gracefully handle broken or missing internal labels without failing compilation
#show link: it => {
  if type(it.dest) == label {
    let matches = query(it.dest)
    if matches.len() > 0 {
      it
    } else {
      it.body
    }
  } else {
    it
  }
}
