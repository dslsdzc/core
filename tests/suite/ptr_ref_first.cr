// M1 回归（终审）：ref 类型为编译单元内首个动态类型时，p+1 必须按元素缩放。
// 旧实现：首个用户类型（此处 &int）拿下标 8 = TI_DEX_S 哨兵 → is_ptr_var 守卫误触发
// → p+1 退化为字节加（&x + 1）→ 地址差为 1 而非 8。
// 修复后：占位表项占住下标 8，&int 从 9 起 → PTR_ADD 按 8 字节元素缩放。
// 断言用 @raw_int 取地址原值求字节差（确定性；不依赖局部槽布局）。
fn main() -> int:
    x: mut = 42
    p := &x
    q := p + 1      // 必须 = &x + 8（一个 int 元素），而非 &x + 1 字节
    if runtimeRawInt(q) - runtimeRawInt(p) != 8:
        return 1
    return 0
