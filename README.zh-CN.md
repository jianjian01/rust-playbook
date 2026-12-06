# Rust 工程实践手册（rust-playbook）

[![skills.sh](https://skills.sh/b/jianjian01/rust-playbook)](https://skills.sh/jianjian01/rust-playbook)
[![Verify Skills](https://github.com/jianjian01/rust-playbook/actions/workflows/verify.yml/badge.svg)](https://github.com/jianjian01/rust-playbook/actions/workflows/verify.yml)
[![License: Apache-2.0](https://img.shields.io/badge/License-Apache_2.0-blue.svg)](./LICENSE)

[English](./README.md) | 简体中文

面向 AI 编程助手的 Rust 工程实践 Skill 库。按需提供语言特性与版本参考、可执行重构指南、软件设计契约以及证据驱动的质量与发布评审门禁，帮助助手结合项目约束做出可靠的工程判断。

## 安装

使用 [Agent Skills CLI](https://github.com/vercel-labs/skills)（`npx skills`）一键安装：

```bash
# 交互式安装（选择需要安装的 Skill 和目标 AI 助手）
npx skills add jianjian01/rust-playbook

# 全局安装全部 Skill
npx skills add jianjian01/rust-playbook --all -g

# 仅安装指定层次的 Skill
npx skills add jianjian01/rust-playbook --skill rust-reference
npx skills add jianjian01/rust-playbook --skill rust-refactoring
npx skills add jianjian01/rust-playbook --skill rust-design-guidelines
npx skills add jianjian01/rust-playbook --skill rust-engineering-quality

# 预览仓库中可用的 Skill（不执行安装）
npx skills add jianjian01/rust-playbook --list
```

也可以在 **Claude Code** 中直接通过插件市场安装：

```bash
/plugin marketplace add jianjian01/rust-playbook
/plugin install rust-playbook@rust-playbook
```

## 四层架构

每一层都是一个独立、符合通用 `SKILL.md` 规范的 Skill，遵循严格的单点事实来源（SSOT）边界：

| 层次 | Skill | 定位 | 什么时候读取 |
|---|---|---|---|
| **第一层** | [`rust-reference`](./skills/rust-reference/SKILL.md) | 核对准确事实：Rust 2024 Edition、1.85 之后逐版本特性、求值语义及容易混淆的边界 | 主动查询语言事实，或某项语言/版本细节会改变实现选择时 |
| **第二层** | [`rust-refactoring`](./skills/rust-refactoring/SKILL.md) | 执行有界重构、跳出编译错误循环、比较实现权衡与性能取舍 | 重构 Rust 代码、排查借用/生命周期/性能问题，或在多种合理实现间权衡时 |
| **第三层** | [`rust-design-guidelines`](./skills/rust-design-guidelines/SKILL.md) | 治理公共 API SemVer、模块/crate 边界、Cargo feature 加性、数据/CLI 契约与 `unsafe`/FFI soundness | 设计或修改公共 API、Trait、Cargo feature、持久化/CLI 格式或 `unsafe`/FFI 封装时 |
| **第四层** | [`rust-engineering-quality`](./skills/rust-engineering-quality/SKILL.md) | 评价代码质量与可维护性、基于证据评审 PR、识别假绿测试与把关发版就绪度 | 评审 diff/PR、审计代码或测试质量，或决定候选版本能否安全发布时 |

## 如何使用

安装完成后，AI 编程助手会自动发现这些 Skill，并在遇到对应场景时按需加载相关层次；你也可以在对话中直接点名某个 Skill 进行针对性检查。

### 典型使用场景

- **核对版本与语义事实（`rust-reference`）**
  > “项目 MSRV 是 1.85、Edition 2024，这里能直接用 `let` chains 吗？如果不能，推荐的降级写法是什么？”
  > “帮我核对一下这段 `if let` 里的临时值在 Rust 2024 下会不会改变 `Drop` 顺序。”

- **代码重构与方案权衡（`rust-refactoring`）**
  > “重构 `src/parser.rs` 里不必要的 `.clone()`，同时避免把生命周期扩散到整个 crate。”
  > “这个内部传输层应该用具体类型、闭集枚举还是 `dyn Trait`？帮我对比利弊。”

- **接口设计与工程契约审查（`rust-design-guidelines`）**
  > “帮我评审 `src/client.rs` 新增的公共 API，检查 SemVer 风险、RPIT 捕获/auto-trait 泄漏和 panic 契约。”
  > “审计这段 `unsafe`/FFI 封装，完善它的 `# Safety` 和 `// SAFETY:` 证明链。”

- **PR 评审、代码质量与发版把关（`rust-engineering-quality`）**
  > “评审这个 PR diff，重点排查新引入的回归、锁作用域延长陷阱和缺失的失败后状态测试。”
  > “对这个候选版本做一次发版就绪审计（打包产物、feature 组合、MSRV 与回滚风险）。”

### 助手会自动完成什么

1. **先探测项目约束**：检查 `Cargo.toml`（`edition`、`rust-version`、crate 类型、`[features]`、`[lints]`）、`rust-toolchain.toml` 以及仓库既有约定。
2. **按需渐进加载**：先读轻量的 `SKILL.md` 路由索引，再只读取当前任务对应的 `references/*.md` 专题文件。
3. **尊重项目约定**：显式说明权衡与例外，当规范与项目已有约定冲突时以项目为准。

## 设计初衷

这不是一本给人类看的 Rust 教程，也不是 Rust Reference 的镜像。现代大语言模型已经熟悉基础所有权和语法，但在真实 Rust 工程中，它们真正容易失误的地方在于：

- **版本与语义盲区**：误判 MSRV（最低支持 Rust 版本）、混淆 Rust 2021 与 2024 Edition 语义，或在求值顺序、临时值生命周期延长、`Drop` 顺序等边界上踩坑。
- **平庸或教条的实现**：无脑使用 `.clone()` 或 `Arc<Mutex<T>>` 绕过编译器，或者在不必要的场景过度抽象。
- **失控的设计边界**：无意中破坏公共 API 的 SemVer 兼容性或 auto-trait、违背 Cargo feature 加性，或写出不满足 soundness 的 `unsafe`/FFI 封装。
- **缺证据的审查与假绿发布**：拿风格细节阻断干净 PR，却漏掉部分提交污染、锁作用域延长、假绿测试或打包后缺失资源的 `.crate` 产物。

`rust-playbook` 针对这些问题提供高信噪比、渐进式披露的知识模块。所有 Skill 内容均使用英文编写，以获得更高的 token 效率，并与 Rust 官方术语及编译器诊断信息保持一致。

## 基线与范围

- **版本基线**：以 **Rust 2024 Edition（Rust 1.85.0）** 为基线，并持续提供 1.85 之后每个稳定版本中会影响日常编码或 MSRV 决策的更新特性说明。
- **适用范围**：聚焦**通用 Rust 工程**（`core`、`alloc`、`std`、语言语义与 Cargo 工程机制），不绑定特定的异步运行时或业务框架。
- **规范兼容**：遵循通用 Agent Skills（`SKILL.md`）规范（YAML frontmatter + `references/` 按需加载），兼容所有支持该规范的 AI 编程助手。

## 编写原则

1. **高信噪比**：只记录真正会改变 AI 输出决策的事实、边界与权衡，跳过基础教科书内容。
2. **渐进式披露**：顶层 `SKILL.md` 保持精简，详细参考按主题拆分为 `references/*.md` 按需读取。
3. **先探测约束，再给建议**：任何建议前先确认项目的 `edition`、MSRV、`lib`/`bin` 类型、`no_std` 与 workspace lint 约束。
4. **项目约定优先**：每条规范都显式说明例外情况；当与目标仓库已有约定冲突时，以项目约定为准。

## 项目目录与内容列表

```text
rust-playbook/
├── README.md
├── README.zh-CN.md
├── LICENSE
├── scripts/
│   └── verify.sh
└── skills/
    ├── rust-reference/                      # 第一层：Rust 2024、1.85–1.104+ 版本特性与语义参考（31 篇）
    │   ├── SKILL.md
    │   └── references/
    │       ├── edition-2024.md
    │       ├── edition-2024/
    │       │   ├── cargo.md
    │       │   ├── if-let-scope.md
    │       │   ├── let-chains.md
    │       │   ├── macros.md
    │       │   ├── patterns-and-inference.md
    │       │   ├── rpit-capture.md
    │       │   ├── rustdoc-and-rustfmt.md
    │       │   ├── standard-library.md
    │       │   ├── tail-expression-scope.md
    │       │   └── unsafe.md
    │       ├── releases/
    │       │   ├── 1.85-1.89.md
    │       │   ├── 1.90-1.94.md
    │       │   ├── 1.95-1.99.md
    │       │   └── 1.100-1.104.md
    │       └── semantics/
    │           ├── async-and-pin.md
    │           ├── atomics-and-memory-model.md
    │           ├── borrowing-and-variance.md
    │           ├── const-evaluation.md
    │           ├── evaluation-and-drop.md
    │           ├── ffi-and-unwinding.md
    │           ├── initialization-and-ownership-transfer.md
    │           ├── io-and-buffering.md
    │           ├── iterators-and-collection-contracts.md
    │           ├── macros-and-derive.md
    │           ├── memory-layout-and-ub.md
    │           ├── numeric-semantics.md
    │           ├── target-and-platform.md
    │           ├── text-and-paths.md
    │           └── traits-and-dispatch.md
    ├── rust-refactoring/                    # 第二层：重构执行协议与 9 篇权衡 Playbook（11 篇）
    │   ├── SKILL.md
    │   └── references/
    │       ├── 00-refactoring-protocol.md
    │       ├── abstraction-detox-and-types.md
    │       ├── async-concurrency-and-lifecycle.md
    │       ├── borrowing-and-clones.md
    │       ├── data-topology-and-mutability.md
    │       ├── failure-semantics-and-errors.md
    │       ├── performance-and-data-layout.md
    │       ├── profiling-and-benchmarks.md
    │       ├── state-machines-and-recovery.md
    │       └── testability-and-build-health.md
    ├── rust-design-guidelines/              # 第三层：设计门禁与 12 篇 API/SemVer/Soundness 契约（13 篇）
    │   ├── SKILL.md
    │   └── references/
    │       ├── 00-design-review-protocol.md
    │       ├── cli-and-config-contracts.md
    │       ├── data-format-and-persistence-contracts.md
    │       ├── fallibility-and-async-contracts.md
    │       ├── features-and-platform-support.md
    │       ├── ffi-boundary-contracts.md
    │       ├── modules-crates-and-dependencies.md
    │       ├── opaque-returns-and-auto-traits.md
    │       ├── public-api-semver.md
    │       ├── standard-trait-laws.md
    │       ├── trait-extension-and-dispatch.md
    │       └── unsafe-soundness-contracts.md
    └── rust-engineering-quality/            # 第四层：代码质量、PR 审查、测试有效性与发版门禁（5 篇）
        ├── SKILL.md
        └── references/
            ├── change-review-and-scope.md
            ├── code-quality-and-maintainability.md
            ├── delivery-and-release-readiness.md
            └── test-effectiveness.md
```

## 校验

全部 Skill 的 frontmatter、路由表、相对链接以及 L2–L4 的 27 篇 Rust 2024 doctest 均通过 [`scripts/verify.sh`](./scripts/verify.sh) 自动校验：

```bash
# 使用当前默认 rustdoc 工具链校验
./scripts/verify.sh

# 或指定多个已安装的 Rust 工具链批量校验
RUSTDOC_TOOLCHAINS="default 1.89" ./scripts/verify.sh
```

## 开源协议

基于 [Apache License, Version 2.0](./LICENSE) 开源。
