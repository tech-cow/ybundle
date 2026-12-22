# Snapshot and Capso

Snapshot is an independent macOS utility derived from [Capso v1.4.1](https://github.com/lzhgus/Capso/tree/v1.4.1) by lzhgus. The original [MIT copyright and permission notice](Vendor/Capso-LICENSE) ships in this directory and in the application bundle.

- `Vendor/` contains selected Swift files from Capso’s AnnotationKit, CaptureKit, OCRKit and SharedKit packages. The selection omits unrelated app services. Changes include the spotlight mask, scroll alignment interfaces and a smaller settings layer.
- `Sources/` adapts the inline selection, markup canvas, text editing, keyboard handling and notification views. Snapshot supplies its own app entry point, compact toolbar, recording and clipboard workflow, profile format and packaging.
- `Demos/` renders scripted examples using the same toolbar and annotation renderer as the app. Only the fixture window is eligible for capture. The demo generator never selects a display as its recording source.

Snapshot uses its own bundle identifier, settings and cache. It does not import an installed Capso application or its data.
