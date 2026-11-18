# begin Nimble config (version 2)
when withDir(thisDir(), system.fileExists("nimble.paths")):
  include "nimble.paths"
# end Nimble config

# Each build fails on a style mistake or on a symbol that nothing uses.
switch("styleCheck", "usages")
switch("styleCheck", "error")
switch("experimental", "strictFuncs")
switch("hint", "XDeclaredButNotUsed:on")
switch("hintAsError", "XDeclaredButNotUsed:on")
switch("warning", "UnusedImport:on")
switch("warningAsError", "UnusedImport:on")
