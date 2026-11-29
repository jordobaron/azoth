# Limnen

Limnen is a GPU-rendered, declarative GUI library for Nim, built on WebGPU
(wgpu-native), GLFW, FreeType and HarfBuzz. Azoth takes its window,
widgets, layout, text, Markdown, drawings and book reader (`limnen/books`)
from Limnen. The developer of Azoth makes Limnen too, thus a change can go
into Limnen.

## The checkout

- Limnen is a separate repository, `jordobaron/limnen` on GitHub, and it
  is private. Azoth builds against the checkout of Limnen next to it,
  `../limnen`, through `nimble.develop`. The build, the tests and the lint
  of Azoth all need this checkout.
- When `../limnen` is not there, ask the developer if you can clone it.
  Never clone it without explicit permission. After the permission, run
  `git clone https://github.com/jordobaron/limnen.git ../limnen`, then
  `nimble fetchdeps` in `../limnen`.
- `../limnen/AGENTS.md` lists the system libraries that the build needs.
  Nimble gets the WebGPU bindings of Limnen, nim-webgpu, from GitHub, and
  the first build downloads wgpu-native.

## A change in Limnen

- Put a fix or a feature into Limnen when it belongs to the library, such
  as a widget, the layout or the book reader.
- Before you write code in Limnen, read `../limnen/AGENTS.md` and the
  files of `../limnen/agents/` that it names.
- A change in Limnen needs its own tests in Limnen. `nimble test` and
  `nimble lint` must pass in both repositories.
- A change to the API of Limnen also changes its docs in
  `../limnen/docs/src`.
- The change is a commit in the Limnen repository. `agents/commits.md`
  tells the order of the pushes.
