## The controls that the settings modal and the reader share: a row with a
## label, and a switch.

import limnen
import ./theme

proc SettingRow*(label: string, last = false, gap = 24'f32,
                 wrap = false): Widget =
  ## A row with the label at the left. Add the control as its child. The
  ## last row of a list has no line below it.
  gui:
    Row(wrap = wrap, justify = SpaceBetween, align = Center, gap = gap,
        padding = insets(16, 0),
        borderWidth = insets(0, 0, (if last: 0 else: 1), 0),
        borderColor = line):
      Text(text = label, size = 13.5, weight = FontWeight.Medium,
           lineHeight = 1.35, color = inkStrong)

proc Switch*(on: bool, action: proc (), width = 40'f32, height = 24'f32,
             knob = 18'f32, inset = insets(0, 2), key = "",
             keepsFocus = false): Widget =
  ## The knob goes to the right and the ground turns gilt while the switch
  ## is on. `inset` is the space around the knob.
  let ground = if on: gilt else: surface5
  gui:
    Button(key = key, onClick = action, keepsFocus = keepsFocus,
           width = width, height = height, shrink = 0, padding = inset,
           radius = 999, justify = (if on: End else: Start), align = Center,
           background = ground, hoverBackground = ground,
           pressBackground = ground, borderWidth = 1,
           borderColor = (if on: gilt else: lineStrong)):
      Box(width = knob, height = knob, radius = 999,
          background = (if on: onAccent else: inkMuted))
