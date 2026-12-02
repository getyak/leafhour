# iPhone reads synchronized account notes from the reading page

The reader's Notes tool loads the current edition's account notes and combines them with device notes. Drafts remain in their existing local section. If the service temporarily fails, the view identifies its previously synchronized copy and offers Retry. The original note action opens the verified passage in the current reader.

An iPhone 17 Pro Simulator test used an isolated account and a simulated records service. The Web note became available only after the book opened. It appeared in the reading tools, remained visible with the offline label after backgrounding and an HTTP 503, and opened its chapter 2 source from the cached preview.
