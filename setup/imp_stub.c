/* 补上 `__imp_hypot` 这个导入符号。
 *
 * 背景：Swift for Windows 6.4.3 的工具链用 `-MD` 编译，生成的代码通过 IAT
 * 引用 `hypot`；但链接时用的是静态 CRT（libucrt.lib），里面只有 `hypot`
 * 本体、没有对应的 `__imp_hypot` 导入符号，于是链接报
 * `undefined symbol: __imp_hypot`。
 *
 * 这里定义一个数据符号指向 CRT 里的 `hypot` 本体，再把目标文件打成
 * `imp_hypot.lib` 放进 Swift SDK 的库目录，包清单里用
 * `.linkedLibrary("imp_hypot")` 链上它即可。
 *
 * 生成与安装见同目录的 install-imp-hypot.sh。
 */
extern double hypot(double, double);
double (*__imp_hypot)(double, double) = hypot;
