# 怎么推到 GitHub

**这台机器推不上去**：代理对 `github.com:443` 返回 `CONNECT tunnel failed, response 502`，
`git push` 必然失败；`api.github.com` 能通但 REST API 不支持 git 推送。所以仓库先留在本地，
按下面任意一种方式带到能上 GitHub 的机器上推。

## 方式 A：用 bundle 文件（推荐，单文件带走）

`windowfolk-windows.bundle`（11 MB）包含完整提交历史，一个文件就够。

```bash
# 1. 把 windowfolk-windows.bundle 拷到新机器，然后：
git clone windowfolk-windows.bundle windowfolk-windows
cd windowfolk-windows

# 2. 在 GitHub 网页建空仓库（名字 windowfolk-windows，公开）：
#    https://github.com/new?name=windowfolk-windows&visibility=public
#    千万不要勾 "Add a README" / ".gitignore" / "license"，否则要先 merge

# 3. 指向你的仓库并推送
git remote set-url origin https://github.com/<你的用户名>/windowfolk-windows.git
git push -u origin main
```

## 方式 B：直接拷整个目录

把整个工作目录拷过去（`.git` 在里面即可），跳过第 1 步，其余相同。

```bash
cd <拷过来的目录>
git remote add origin https://github.com/<你的用户名>/windowfolk-windows.git
git push -u origin main
```

> 注意：目录里有 `msvc-tools/`、`msvc-sdk/`、`swift-installer.exe` 共约 3.3 GB，
> 都在 `.gitignore` 里，不会进仓库；但**拷贝时如果嫌慢可以先不拷**，新机器按
> README 第 2 步重新准备即可。

## 建仓库时注意

- 名字 `windowfolk-windows`，**公开**。
- **不要**初始化 README / .gitignore / LICENSE，否则远端先有一个提交，推送时要先 merge。
- 推上去之后应该看到 551 个文件、约 11 MB、3 个提交，分支 `main`。

## 作者信息（可选，但建议先改）

当前三条提交的作者是占位值：`Windowfolk Port <port@localhost>`。想改成你自己：

```bash
git config user.name  "你的名字"
git config user.email "你的邮箱"

# 只改最新一条
git commit --amend --reset-author --no-edit

# 或改全部（三条都改）
git rebase -r --root --exec 'git commit --amend --no-edit --reset-author'
```

改完再推。已经推上去之后要改就得 force push，所以**建仓库时就先设好**。

## 推完之后

新机器上继续开发时，每次改完：

```bash
git add -A
git commit -m "说明这次改了什么"
git push
```

`windowfolk-windows.bundle` 是给这次交接用的快照，推成功之后可以删掉。
