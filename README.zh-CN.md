# rust-skills

[English](./README.md) | 简体中文

面向 AI 编程助手的 Rust 工程实践 Skill 库。按需提供语言特性与版本参考、代码重构指南和程序设计规范，帮助助手结合项目约束做出合理的工程判断。

## 安装

使用 [Agent Skills CLI](https://github.com/vercel-labs/skills)（`npx skills`）一键安装：

```bash
# 交互式安装（选择需要安装的 Skill 和目标 AI 助手）
npx skills add jianjian01/rust-skills

# 全局安装全部 Skill
npx skills add jianjian01/rust-skills --all -g

# 仅安装指定层次的 Skill
npx skills add jianjian01/rust-skills --skill rust-reference
npx skills add jianjian01/rust-skills --skill rust-refactoring
npx skills add jianjian01/rust-skills --skill rust-design-guidelines

# 预览仓库中可用的 Skill（不执行安装）
npx skills add jianjian01/rust-skills --list
```

## 三层架构

每一层都是一个独立、符合通用 `SKILL.md` 规范的 Skill，拥有清晰的触发边界：

| 层次 | Skill | 定位 | 什么时候读取 |
|---|---|---|---|
| **第一层** | [`rust-reference`](./skills/rust-reference/SKILL.md) | 核对准确事实：Rust 2024 Edition、1.85 之后逐版本特性、求值语义及容易混淆的边界 | 用户主动查询，或某项语言/版本事实会改变实现选择时 |
| **第二层** | [`rust-refactoring`](./skills/rust-refactoring/SKILL.md) | 帮助 AI 识别决定因素、比较方案权衡、发现典型反例 | 代码重构、代码审查，或存在多种合理写法需要权衡时 |
| **第三层** | [`rust-design-guidelines`](./skills/rust-design-guidelines/SKILL.md) | 帮助 AI 判断接口契约、模块职责与工程不变量 | 涉及公共 API、跨模块/跨 crate 设计、Trait 规范或 `unsafe` 契约时 |

## 如何使用

安装完成后，AI 编程助手会自动发现这些 Skill，并在遇到对应场景时按需加载相关层次；你也可以在对话中直接点名某个 Skill 进行针对性检查。

### 典型使用场景

- **核对版本与语义事实（`rust-reference`）**
  > “项目 MSRV 是 1.85、Edition 2024，这里能直接用 `let` chains 吗？如果不能，推荐的降级写法是什么？”
  > “帮我核对一下这段 `if let` 里的临时值在 Rust 2024 下会不会改变 `Drop` 顺序。”

- **代码重构与方案权衡（`rust-refactoring`）**
  > “审查 `src/parser.rs` 里不必要的 `.clone()`，给出更合理的所有权/借用重构方案。”
  > “这是一个 library crate，这个错误类型应该用枚举还是 trait object？帮我对比利弊。”

- **接口设计与工程契约审查（`rust-design-guidelines`）**
  > “帮我评审 `src/client.rs` 新增的公共 API，检查 SemVer 风险、标准 Trait 实现和 panic 契约。”
  > “审计这段 `unsafe` 封装，完善它的 `SAFETY` 不变量说明。”

### 助手会自动完成什么

1. **先探测项目约束**：检查 `Cargo.toml`（`edition`、`rust-version`、crate 类型、`[lints]`）、`rust-toolchain.toml` 以及仓库既有约定。
2. **按需渐进加载**：先读轻量的 `SKILL.md` 路由索引，再只读取当前任务对应的 `references/*.md` 专题文件。
3. **尊重项目约定**：显式说明权衡与例外，当规范与项目已有约定冲突时以项目为准。

## 设计初衷

这不是一本给人类看的 Rust 教程，也不是 Rust Reference 的镜像。现代大语言模型已经熟悉基础所有权和语法，但在真实 Rust 工程中，它们真正容易失误的地方在于：

- **版本与语义盲区**：误判 MSRV（最低支持 Rust 版本）、混淆 Rust 2021 与 2024 Edition 语义，或在求值顺序、临时值生命周期延长、`Drop` 顺序等边界上踩坑。
- **平庸或教条的实现**：无脑使用 `.clone()` 或 `Arc<Mutex<T>>` 绕过编译器，或者在不必要的场景过度抽象。
- **失控的设计边界**：无意中破坏公共 API 的 SemVer 兼容性、错误设计 Cargo feature，或写出不满足 soundness 的 `unsafe` 封装。

`rust-skills` 针对这些问题提供高信噪比、渐进式披露的知识模块。所有 Skill 内容均使用英文编写，以获得更高的 token 效率，并与 Rust 官方术语及编译器诊断信息保持一致。

## 基线与范围

- **版本基线**：以 **Rust 2024 Edition（Rust 1.85.0）** 为基线，并持续提供 1.85 之后每个稳定版本中会影响日常编码或 MSRV 决策的更新特性说明。
- **适用范围**：聚焦**通用 Rust 工程**（`core`、`alloc`、`std`、语言语义与 Cargo 工程机制），不绑定特定的异步运行时或业务框架。
- **规范兼容**：遵循通用 Agent Skills（`SKILL.md`）规范（YAML frontmatter + `references/` 按需加载），兼容所有支持该规范的 AI 编程助手。

## 仓库结构

```text
rust-skills/
├── README.md
├── README.zh-CN.md
├── LICENSE
└── skills/
    ├── rust-reference/            # 第一层：特性、版本（1.85+）与语义边界
    │   ├── SKILL.md
    │   └── references/
    ├── rust-refactoring/          # 第二层：方案权衡、反例与重构指南
    │   ├── SKILL.md
    │   └── references/
    └── rust-design-guidelines/    # 第三层：公共 API、SemVer、模块与 unsafe 契约
        ├── SKILL.md
        └── references/
```

## 编写原则

1. **高信噪比**：只记录真正会改变 AI 输出决策的事实、边界与权衡，跳过基础教科书内容。
2. **渐进式披露**：顶层 `SKILL.md` 保持精简，详细参考按主题拆分为 `references/*.md` 按需读取。
3. **先探测约束，再给建议**：任何建议前先确认项目的 `edition`、MSRV、`lib`/`bin` 类型、`no_std` 与 workspace lint 约束。
4. **项目约定优先**：每条规范都显式说明例外情况；当与目标仓库已有约定冲突时，以项目约定为准。

## 开源协议

基于 [Apache License, Version 2.0](./LICENSE) 开源。
