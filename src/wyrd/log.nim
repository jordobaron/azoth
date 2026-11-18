## Reports the errors that Wyrd can live with, on stderr. The app goes on,
## and the message tells what did not happen.

proc warn*(message: string) =
  stderr.writeLine "[wyrd] ", message

proc fail*(action: string) =
  ## Reports the exception that is handled now, as "cannot <action>: why".
  warn("cannot " & action & ": " & getCurrentExceptionMsg())
