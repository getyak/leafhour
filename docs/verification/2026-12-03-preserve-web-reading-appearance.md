# Native reading checkpoints preserve Web appearance

The account progress endpoint now applies appearance fields explicitly supplied by a client and carries forward the prior values for omitted fields. It still validates the incoming source position and applies the existing revision check.

All 51 targeted service and reader tests passed. Against the built reader and a temporary local account, a Web checkpoint saved type size 28, Night, line height 2.2, and first-line indentation. An iOS-shaped request advanced the revision while sending a source coordinate and no appearance fields. Reopening in Chromium rendered the same four preferences and applied the Night theme.
