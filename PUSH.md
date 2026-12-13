# 仓库地址与换机接手

## 已经推上去了

```
https://github.com/xhhh000/windowfolk-windows
```

- 分支 `main`，6 个提交，551 个文件，约 11 MB
- 本地 HEAD 与远端一致：`e9be4ee`
- 工作区干净，没有未提交的改动

## 换台电脑怎么接手

```bash
git clone git@github.com:xhhh000/windowfolk-windows.git
cd windowfolk-windows
```

克隆下来只有源码，`msvc-tools/`、`msvc-sdk/`、`swift-installer.exe` 这 3.3 GB
工具链在 `.gitignore` 里，不进仓库，要按 `README.md` 第 2 步在新机器上重新准备。
**不要**直接去拷旧机器的这几个目录，路径是写死的绝对路径，拷过去反而更麻烦。

新机器第一次编译：

```bash
bash scripts/build.sh          # 编译核心 + 外壳，自动复制运行时 DLL
bash scripts/run-suites.sh     # 跑测试，应当是 605 tests / 141 suites
```

前置条件、工具链版本、每一步在做什么，都写在 `README.md` 里；踩过的坑和
「为什么这么做」都写在 `HANDOVER.md` 里（12 条）。新机器上出问题先翻这两个文件。

## 这台机器的 SSH 配置（如果新机器也连不上 GitHub）

这台机器上 `github.com:443` 被代理拦死（`CONNECT tunnel failed, response 502`，
连试 8 次全失败），`curl https://github.com` 超时，但 `ssh.github.com:443`
**直连是通的**。所以这里改走 SSH 的 443 端口通道：

`~/.ssh/config`

```
Host github.com
  HostName ssh.github.com
  Port 443
  User git
  IdentityFile ~/.ssh/id_ed25519
  StrictHostKeyChecking accept-new
```

配好之后 `git clone git@github.com:...` 和 `git push` 会自动走 443，
不用记特殊命令。公钥用 ed25519、无口令，已经加到 GitHub 账号 `xhhh000` 下。

新机器如果 `git push` 报 `Connection timed out` 或 502，照抄上面这段配置，
再把自己机器的公钥（`~/.ssh/id_ed25519.pub`）加到
<https://github.com/settings/ssh/new> 即可。SSH key 加一次永久有效。

## 提交作者是占位值

当前 6 个提交的作者都是 `Windowfolk Port <port@localhost>`。想改成自己：

```bash
git config user.name  "你的名字"
git config user.email "你的邮箱"

# 改全部历史
git rebase -r --root --exec 'git commit --amend --no-edit --reset-author'
git push --force-with-lease
```

只影响之后的新提交就不用改历史，直接 set config 即可。

## 之后每次改完

```bash
git add -A
git commit -m "说明这次改了什么"
git push
```

## bundle 文件可以删了

`windowfolk-windows.bundle`（11 MB）是推送前准备的离线交接包，现在远端已经有了，
这个文件不再需要。留着也无害，只是占 11 MB。
