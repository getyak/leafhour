// Authored public guides. Each locale describes the same task in its own language.
export const readingGuideCopy = {
  'deep-reading-ai': {
    en: {
      title: 'How to read a whole book deeply in the AI era',
      description: 'A practical reading method for the AI era. Read the original, ask about the passages that stop you, and keep notes you can return to as you finish the book.',
      introduction: `Choose one book you would like to understand well enough to discuss a month from now. Read a few pages, stop at a passage that changes your understanding, and write down what you think it means. Then use AI to check the details you could not settle by rereading.`,
      body: `## Start with a question you can carry through the book

For a novel, try “What does the narrator let me know before the characters find out?” For a work of nonfiction, try “What would I need to believe for the author's argument to hold?” Write the question at the start. When you return tomorrow, it gives you somewhere to pick up besides the page number.

## Read a few pages before asking for help

Finish a scene or a section and choose one sentence you want to keep. Rephrase it with the page closed. Open the source again and check the part your rephrasing glossed over: a condition, a change of speaker, or a word used in a narrower sense than usual. If you still have a question, give the assistant that passage and ask which words support its reading.

## Try it with Alice's opening chapter

Alice wonders, “What is the use of a book … without pictures or conversations?” In one sentence she tells us what makes a book worth her attention. Read the next paragraph and ask what catches her attention there. Compare the two moments before asking the assistant how the chapter moves from boredom to curiosity. [Read the edition at Project Gutenberg](https://www.gutenberg.org/ebooks/11).

## Leave a note you can start from tomorrow

At the end of a session, keep one observation and one open question. After finishing the book, look back for a place where your initial answer changed. Quote the passage that changed it and explain why. In Leafhour, you can keep your own notes beside the source and reopen the marked passage when you need to check it.`,
    },
    'zh-Hans': {
      title: 'AI 时代，怎么深度读完一本书？',
      description: '从自己想读的一本书开始，每次读几页，卡住时对着原文问 AI，读完后用书中的段落回看自己的理解。',
      introduction: `挑一本你想在一个月后还聊得起来的书。先读几页，遇到让你停下来的句子，用自己的话写下读到的意思。重读之后还有疑问，再请 AI 帮你看那一段。`,
      body: `## 带着一个问题开读

读小说，可以问「读到这里，我比人物多知道了什么？」读论说类书，可以问「作者的结论需要哪些前提？」开读时先记下来。第二天再翻开书，你找回的不只是页码，还有昨天读到一半的那个问题。

## 先试着复述，再回原文核对

读完一个小节或一幕，选一句重要的话，合上书试着复述。再翻回来找自己略过去的部分，可能是「只有……才」这样的条件，也可能是说话的人换了。要是仍然读不通，就把那一段交给 AI，追问它根据的是原文里的哪几个词。

## 用《爱丽丝梦游仙境》的开篇练一次

爱丽丝嫌姐姐看的书没有图画，也没有对话。读到这里，你可以先写一句「什么样的东西能让她愿意把注意力放上去？」接着读下一段，看看是什么把她的注意力拉了过去。到这一步，再问阅读助手，作者怎样把场面从无聊带向好奇。[查看 Project Gutenberg 的英文底本](https://www.gutenberg.org/ebooks/11)。

## 给明天的自己留一句话

每次收书前，留下一条读出来的东西和一个还没想清楚的问题。全书读完，翻回最初的记录，找出哪一段改变了你的想法，把原句和原因一起记下。Leafhour 可以把笔记留在它所对应的原文旁，回读时直接打开那一段。`,
    },
  },
  'bilingual-epub': {
    en: {
      title: 'How to read an English EPUB with Chinese translation',
      description: 'Import an English EPUB into Leafhour, open the Chinese translation beside the original, and try paragraph-by-paragraph bilingual reading with Alice in Wonderland.',
      introduction: `Open an English EPUB in Leafhour and read in the original until a paragraph stops you. Put the Chinese translation beside it, then go back to the English and locate the phrase that caused the trouble. The comparison is most useful when you have a specific question about the sentence.`,
      body: `## Import a book you can open as an EPUB

Save a usable, DRM-free copy of the file. In the web reading room, sign in, choose to bring a book, and select the EPUB. When import finishes, open the book and check that the table of contents and the start of a chapter make sense. EPUB usually works well for text that needs to reflow on a phone. A scanned PDF may need text recognition before you can work with its sentences.

## Compare a difficult paragraph

In the web reader, switch to the bilingual view to compare the English and Chinese for a paragraph that has a translation. If a passage only has the original, keep reading or request a translation where available. Generated translations are drafts and coverage can vary by book and passage.

## Try it on one line from Alice

In Alice's first question, the construction “What is the use of a book …?” carries her impatience. In Chinese, “要这样一本书有什么用？” keeps the bite of the question. Check that your reading also accounts for what follows: she's thinking about pictures and conversations. Read the next paragraph in English to see where her attention goes. [Check the English edition at Project Gutenberg](https://www.gutenberg.org/ebooks/11).

## When should you stay in the original?

If you can follow who did what and why, keep going. Switch to the bilingual view when a phrase changes a relationship, a condition, or the tone of a conversation. After you check it, return to the original paragraph and read it once through.`,
    },
    'zh-Hans': {
      title: '英文 EPUB 怎么中英对照阅读？',
      description: '把英文 EPUB 导入 Leafhour，在同一个段落里查看原文和中文译文。可以先用《爱丽丝梦游仙境》的开篇试读。',
      introduction: `用 Leafhour 打开一本英文 EPUB。能顺着读的时候就读英文，撞上难句再把中文调出来，对照同一段，找出刚刚没读通的地方。`,
      body: `## 导入手头的 EPUB

把可以直接打开、没有 DRM 限制的 EPUB 保存好。登录网页版 Leafhour，在书房选择导入书籍，然后选这个文件。等书出现在书架上，先打开目录，再翻到一章的开头确认正文正常。以文字为主的 EPUB 在手机上通常能随屏幕重排；只有图片的扫描 PDF 可能要先识别文字。

## 打开中文译文，核对同一段英文

在网页版阅读器切到双语对照，已经备有中文译文的段落会显示同一段的英文和中文。遇到还没译的地方，可以接着读原文，也可以在翻译可用时按需请求。AI 译文是草稿，每本书已有译文的范围可能不同。

## 试读《爱丽丝梦游仙境》的一句

爱丽丝想的是 “What is the use of a book …?”。译成「要这样一本书有什么用？」可以听出她的语气。再回到后半句找理由：她嫌书里没有图画和对话。核对完，试试不用译文读下一段，看看什么东西真的引起了她的兴趣。[查看 Project Gutenberg 的英文底本](https://www.gutenberg.org/ebooks/11)。

## 每段都要对照吗？

能读懂谁做了什么、为什么，就继续。值得停下来的往往是那些会改变情节或论证的词，比如一句话的否定、一个人物的反问，或者一个名词前的限定。核对之后，再把整句英文从头读一遍。`,
    },
  },
  'ask-ai-about-a-passage': {
    en: {
      title: 'How to ask AI about a passage while reading a book',
      description: 'Ask an AI reading assistant about the paragraph in front of you. Use these prompts to clarify a phrase, check an interpretation, and return to the original text.',
      introduction: `When the meaning of a paragraph is unclear, start with the original passage and say where you got stuck. Ask the assistant to show the words it is relying on so you can read those words again in context.`,
      body: `## Ask a question that fits the difficulty

- **A sentence is hard to parse.** “What does ‘it’ refer to here? Quote the words in this paragraph that point to your answer.”
- **An argument jumps a step.** “Which claim does the author make explicitly? What assumption would connect it to the next sentence?”
- **A scene seems to change tone.** “What changes between these two paragraphs? Use only the excerpt so I can keep reading without spoilers.”

## Test it on a passage from Alice

Alice complains about a book with no pictures or conversations. Her sister is the person reading it, but we hear Alice's judgment. Ask “Whose opinion is the question expressing, and which words mark it as that person's thought?” Check the phrase “thought Alice” yourself. A second question could ask what this lets us infer about Alice's mood. A good answer will distinguish the evidence from the inference.

## Keep the book and your question together

In Leafhour, open the book, select the relevant words, and use the reading conversation. Give the assistant a narrow task and check any quotation against the book before you save your own explanation. The sample can be read without signing in. Live AI conversation requires sign-in and an available model. You can try the questions above while reading the passage yourself.`,
    },
    'zh-Hans': {
      title: '读书时，怎么让 AI 解释眼前这段原文？',
      description: '给 AI 当前原文和一个具体疑问。用三个现成的提问示例检查指代、论证和语气，再回原句核对解释。',
      introduction: `一段话读了两遍还卡住，可以选出原文，说清楚你停在哪儿。请 AI 指出它依据的词句，这样你能回到书里自己判断。`,
      body: `## 按卡住的地方提问

- **没弄清指代。**「这里的 it 指什么？请指出本段里能支持这个判断的词。」
- **作者好像跳过了一步。**「作者明确说了什么？要走到下一句的结论，中间还需要哪个前提？」
- **同一场景的语气变了。**「前后两段的语气在哪里变了？只用眼前这段举例，别提前讲后面的情节。」

## 用爱丽丝的开场试一个问题

书是姐姐在读，嫌它没图画、没对话的是爱丽丝。试问「这句反问是谁心里的话，原文哪里能看出来？」然后自己找一找 “thought Alice”。还想多问一句的话，可以问「这能看出她当时怎样的心情？」把原文给到的线索和你对人物的推断分开记。

## 把问题留在你当时读到的位置

在 Leafhour 打开书，选中相关原文，再进入阅读对话。让助手先解释你划出的词或句，确认引用对得上，再用自己的话留下一条笔记。公版样章可以直接读。实时 AI 对话需要登录，并且模型服务可用。手边没有可用的模型时，也可以用上面的问题自己重读一遍。`,
    },
  },
  'import-books-iphone': {
    en: {
      title: 'How to import your own EPUB or PDF on iPhone',
      description: 'Bring an EPUB, PDF, TXT or Markdown book from the iPhone Files app into Leafhour. Check the import, open the first chapter, and find the current beta access options.',
      introduction: `Save your EPUB or PDF in the Files app first. In the Leafhour iPhone app, open the library, tap the plus button, and choose that file. Import also accepts plain text and Markdown.`,
      body: `## Find the file before you open Leafhour

In Files, look under Downloads, iCloud Drive, or On My iPhone. If you received the book in Mail or a browser, save it to Files first. Tap it there to confirm that the download finished. For EPUB, use a DRM-free file you have permission to read.

## Import from the library

Open Leafhour and tap the plus button in the library toolbar. Pick the file and wait for the book to appear. Open it and check the start of the first chapter. With a PDF, also check a page from the middle. If the pages are images, text extraction may need extra processing before the text is ready to select.

## Open the same book next time

Continue from the book in your library. If you want the book and reading position available on another device, sign in to the same Leafhour account and check that the book has finished syncing before you switch. A book that is still importing or waiting to sync may only be available on the device you used first.

## If you are trying Leafhour for the first time

See the iPhone beta page for current installation and access options. You can also open the Alice sample in Safari to try the reader immediately, or sign in to the web reading room and bring a supported file there.`,
    },
    'zh-Hans': {
      title: '怎么在 iPhone 上导入自己的 EPUB 或 PDF？',
      description: '从 iPhone 的「文件」App 把 EPUB、PDF、TXT 或 Markdown 导入 Leafhour，检查章节和同步状态，再打开书接着读。',
      introduction: `先把 EPUB 或 PDF 存到 iPhone 的「文件」App。打开 Leafhour 的书房，点工具栏上的加号，从文件选择器里选中这本书。纯文本和 Markdown 也可以用同一个入口导入。`,
      body: `## 先在「文件」里找到原件

可以找一下「下载项」、iCloud Drive 或「我的 iPhone」。如果书在邮件或 Safari 里，先把原件存到「文件」，点开确认已经下载完成。EPUB 请使用自己有权阅读、没有 DRM 限制的文件。

## 选完文件，翻开第一章确认

在 Leafhour 书房点加号，选好文件，等书出现在书架上再打开。EPUB 可以先试一下目录跳转。PDF 还可以翻到中间一页，看看正文是否完整；如果原件是扫描图片，文字可能还需要处理，之后才能选中。

## 换设备前看一眼同步状态

下次从书架打开这本书接着读。如果要在另一台设备上继续，先登录同一个 Leafhour 账号，在原手机上确认书已经同步。仍在导入或等待同步的书，可能暂时只出现在第一次导入的设备上。

## 还没装 iPhone 版？

可以先查看内测页的当前安装方式。想马上看看阅读器，可以用 Safari 直接打开《爱丽丝梦游仙境》的样章，也可以登录网页版书房，导入自己的文件。`,
    },
  },
};
