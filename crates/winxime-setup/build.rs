fn main() {
    // winres 只读文件、不会替我们声明依赖：不写这两行，换图标后 cargo 认为构建脚本
    // 没变，直接复用旧 exe，图标继续是上一版（排查时极易误判成"没生效"）。
    println!("cargo:rerun-if-changed=../../resources/icon.ico");
    println!("cargo:rerun-if-changed=build.rs");

    #[cfg(windows)]
    {
        let mut res = winres::WindowsResource::new();
        res.set_icon("../../resources/icon.ico");
        if let Err(e) = res.compile() {
            // 资源编译失败不应静默：exe 缺图标/清单会导致安装后外观不对，
            // 直接在构建期失败并说明原因。
            println!("cargo:warning=嵌入 Windows 资源失败: {e}");
            std::process::exit(1);
        }
    }
}
