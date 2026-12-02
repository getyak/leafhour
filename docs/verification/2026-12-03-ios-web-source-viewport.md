# iPhone viewport restores a Web source position

The native viewport test opens a long original passage with emoji before a unique marker. A synthetic Web checkpoint specifies the marker's Unicode scalar offset alongside a deliberately different legacy paragraph ratio. The actual TextKit reader on iPhone 17 Pro Simulator places the marker inside the readable viewport and checkpoints the same passage.

Six ReaderViewportTests passed locally on 2026-12-03, including existing top-inset, text selection, and PDF viewport checks.
