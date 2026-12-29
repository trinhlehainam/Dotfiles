; Keep comment injections when overriding nvim-treesitter's Razor query.
([
  (comment)
  (html_comment)
  (razor_comment)
] @injection.content
  (#set! injection.language "comment"))

; Combining every nested element puts HTML ranges out of source order.
; Neovim 0.13 then drops JavaScript and CSS inside those ranges.
; Let HTML parse each outer element with all its descendants exactly once.
((element) @injection.content
  (#not-has-ancestor? @injection.content "element")
  (#set! injection.language "html")
  (#set! injection.include-children)
  (#set! injection.combined))
