# 0.22.0 数据与重建

在仓库根目录运行 python -X utf8 data/build_references.py 输入目录。脚本先校验三个输入的 SHA-256，输出 JSON 与脚本一起入库。常规 Xcode 构建无需下载原始数据。

| 输入 | 来源 | 用途 |
| --- | --- | --- |
| deriv | [MorphyNet 英文派生表](https://github.com/kbatsuren/MorphyNet/blob/378144f64df58c78db5245af19d16a511ccecf3a/eng/eng.derivational.v1.tsv) | 保留本词库中关系唯一、词基和词缀可精确还原拼写的词，最多串联两级。7,695 条。CC BY-SA 3.0，署名及修改说明见 MorphyNet-LICENSE.txt |
| ecdict | [ECDICT](https://github.com/skywind3000/ECDICT) 的 ecdict.csv | 47,378 条中文释义，作为例句查词和用法比较的补充。MIT |
| wn.zip | [Princeton WordNet 3.0](https://raw.githubusercontent.com/nltk/nltk_data/gh-pages/packages/corpora/wordnet.zip) | 为 10,819 个词形各选择一个完整命中该词的英语用例并记录词性。许可及署名见 StudyLexicon-LICENSE.txt |

派生关系描述英语词基和词缀。完整历史词源需要在原条目核实。旧构词助记、搭配、音标和阅读样本统计详见 [StudyLexicon.md](StudyLexicon.md)。例句、关系与释义可能来自不同义项。没有足够依据时不自动判定哪一义适用于当前上下文。

正式计划通过已有的账号服务读取。当前词书进度分子为书架的 learned，分母为书目的 totalWords。按日采样只保存返回成功的非负已学量。缺失值不补零。官方连续天数缺少已证实的字段，使用明确标记的本机连续答题日期。语音等待、隐藏选项及后台时间不计入本机反应计时。自动切题、查词、词本、异常、慢题、听辨和额外强化不产生新的账号写入。
