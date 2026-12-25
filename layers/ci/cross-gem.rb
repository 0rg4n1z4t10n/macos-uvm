# cross-gem.rb RUBY GEMFOLDER, on Linux: a gem's C part with the settings of the macOS Ruby in RUBY, as `gem install` has them in the VM: runs
# its extconf.rb, then make, and shows mkmf.log if that fails. CC, CXX: our cc layer's.
require "fileutils"
require "tmpdir"
root, folder = ARGV.map { |a| File.expand_path(a) }
config = Dir["#{root}/lib/ruby/*/*/rbconfig.rb"].first
Object.send(:remove_const, :RUBY_PLATFORM)
RUBY_PLATFORM = File.basename(File.dirname(config))
Object.send(:remove_const, :RbConfig)
eval(File.read(config).gsub(/^\s*(RUBY_VERSION\.start_with.*|raise .*)$/, ""), TOPLEVEL_BINDING, config)
good = true
Dir["#{folder}/ext/**/extconf.rb"].sort.each do |ext|
  pid = fork do
    Dir.chdir(File.dirname(ext))
    ARGV.replace([])
    $0 = "extconf.rb"
    dir = Dir.mktmpdir
    FileUtils.cp(File.join(File.dirname(config, 2), "mkmf.rb"), dir)
    $:.unshift(dir)
    require "mkmf"
    load ext
    exec "make", "-s"
  end
  Process.wait(pid)
  ok = $?.success?
  puts "#{ok ? "PASS" : "FAIL"} cross #{File.basename(folder)} #{File.basename(File.dirname(ext))}"
  log = File.join(File.dirname(ext), "mkmf.log")
  puts File.read(log)[0, 6000].gsub(/^/, "  | ") if !ok && File.exist?(log)
  good &&= ok
end
exit good
