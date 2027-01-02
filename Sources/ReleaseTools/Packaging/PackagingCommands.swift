import Darwin

extension Command {
    /// Packaging, vendoring and Xcode, each started by the script of its name.
    static let packaging = [
        Command(name: "package", run: Package.command),
        Command(name: "package-helper", run: HelperBuild.command),
        Command(name: "package-check", run: BuildCheck.command),
        Command(name: "install-test", run: InstallTest.command),
        Command(name: "vendor", run: Vendor.command),
        Command(name: "vendor-check", run: VendorCheck.command),
        // Before this opens anything: a 3 it was not given could be a file of its own.
        Command(name: "xcode-build") { words, world in XcodeBuild.command(words, world, terminal: fcntl(3, F_GETFD) >= 0 ? 3 : nil) },
    ]
}
