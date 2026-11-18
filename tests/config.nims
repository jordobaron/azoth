when fileExists(thisDir() & "/../nimble.paths"):
  include "../nimble.paths"
switch("path", "$projectDir/../src")
# The binaries go apart from the sources of the tests.
switch("outdir", "$projectDir/bin")
