# 0.20.0 单词详解数据

打包文件 StudyLexicon.json 包含 26,029 个词条的可用字段。词形 16,900 条，美音 24,734 条，构词记忆 1,339 条，常用搭配 2,038 条。近义、反义和派生关系分别覆盖 10,500、2,242 和 7,734 条。有些词只有部分数据。WordNet 中不同义项的词汇关系不一定适合当前句子，使用时请核对语境。规则构词只在可识别的词基上标注词缀，供助记使用。

开发者可在仓库根目录运行 `python -X utf8 data/build_study_lexicon.py 本机输入目录`。常规 Xcode 构建直接使用已提交的结果，无需下载。各输入文件如下。

| 输入文件 | 来源、统计与授权 |
| --- | --- |
| ecdict.csv、eclic.txt | [ECDICT](https://github.com/skywind3000/ECDICT) 的 ecdict.csv 与 LICENSE，使用词形、频率排序和在阅读样本中出现的词组。MIT 许可见应用内 StudyLexicon-LICENSE.txt。CSV SHA-256 为 d1ecbdf9ee2b920afb6f430ca6b6bb9f559588cf0dff86e04bd255f9390843cc |
| wn.zip | [WordNet 3.0](https://raw.githubusercontent.com/nltk/nltk_data/gh-pages/packages/corpora/wordnet.zip) 的同义集、反义指针、派生关系和短语动词。许可见同一文件。SHA-256 为 cbda5ea6eef7f36a97a43d4a75f85e07fccbb4f23657d27b4ccbc93e2646ab59 |
| ipa.txt | [ipa-dict en_US](https://github.com/open-dict-data/ipa-dict/blob/master/data/en_US.txt) 美音，选首个读音并校订部分词条，许可见 Reading-pronunciation-LICENSE.txt。SHA-256 为 2af6f154a5c363275f052d1f85acedef38ed185ca9745aa4314be77f6b70de67。英音原音与音标按词卡可用字段提供 |
| cet4.json | [四级 senses.json](https://github.com/yiyisheh/CET4-vocabulary/blob/554387c984718cbc504171ad65d694e8c7a6a870/intermediate/senses.json) 的材料义项次数及固定搭配，MIT 许可见 CET4-data-LICENSE.txt。六级用本仓库的 CET6-observations.tsv。两份义项样本口径详见[说明](README.md) |
| tree.json、cet4-卷号.json、cet6-卷号.json | [exam-quiz 固定提交](https://github.com/anonymous99-Rise/exam-quiz/tree/3e3887de4ebc797c0ed812f304b4f8fb04b191ac) 的递归 Git 树与 content/cet4/papers、content/cet6/papers 下脚本列明的 26 套材料。先核对每个 Git blob。只输出聚合频次，不随包分发整卷 |
| study-expressions.tsv | 仓库内整理的常见搭配和构词提示，优先覆盖起始词与常见易混词 |

阅读次数分别统计 6 套四级和 20 套六级的段落匹配、两篇仔细阅读，按原词形忽略大小写，剔除可识别的段号和尾随题干。第三方材料可能有 OCR 误差。未命中只代表该样本未收录。义项次数使用另一组四级原材料标注和六级选词填空答词，不能用来反推上方阅读次数。
