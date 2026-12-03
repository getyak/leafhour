# Mac playback fallback and reader settings

## Playback

The Mac reader previously stopped at an online voice error when book audio preparation required the Seed TTS disclosure. It now starts the system voice at the requested original text offset. The listening bar keeps its transport, text excerpt, and location controls. When falling back from a translated audio edition, the system voice starts at the beginning of the corresponding original paragraph.

The playback menu links to the online voice privacy settings. The server still checks permission for online generation, and account grant changes go through those privacy settings.

The Mac suite uses a signed-in cloud-book fixture with a simulated HTTP 428 reply. It checks live playback state, the exact selected source position, the resulting highlight text, and the privacy link. The normal online edition tests continue to cover original and translation requests and cancellation.

## Reading settings

The toolbar opens a panel inside the reader window. The Text tab shows samples rendered in the actual reading faces and sliders with visible values. Paper shows nine swatches and applies the reader palette immediately. Reading controls original, translation, and parallel views. Translation style and layer order appear when relevant.

In a signed Mac build with an isolated library, opened the bundled Alice edition, checked the typography samples and slider values, switched the paper to Dusk, selected the parallel view, and verified the translation options and explicit missing-translation labels. Closed the panel and checked the native play, pause, and locate controls. The full Mac suite passed 45 tests.
