# One start of the app: opens tmux at a random moment, and says how it ended.
$LOAD_PATH.unshift File.expand_path("../lib", __dir__)
RubyVM::YJIT.enable if defined?(RubyVM::YJIT.enable)
require "obentou"
seed = ARGV[0].to_i
R = Random.new(seed)
sock = "d#{seed}"
c = Obentou::Config.new
c.font "Menlo", size: 24, ligatures: true
c.on(:title) { |_, x| puts x }
c.every(R.rand(0.05..1.0)) { |a| a.display("tick\r\n") }
c.shell("/bin/zsh", "-f", "-i") if seed.odd?
conf = File.join(__dir__, "tmux.conf")
now = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }
start = now.()
stop = start + 14
Thread.new { sleep 40; warn "FROZEN #{seed}"; system("sample #{$$} 2 2>/dev/null | head -150 >&2"); Thread.list.each { |t| warn t.inspect, *t.backtrace.to_a.first(12) }; exit!(3) }
app = nil
opened = false
again = lambda do |a|
  a.quit if now.() > stop
  a.send_text(opened ? "\x02d" : "tmux -L #{sock} -f #{conf} new -A -s x\n")
  opened = !opened
  w = app.instance_variable_get(:@window)
  w.resize(R.rand(300..1400), R.rand(200..900)) if R.rand(3).zero?
  app.send(:change_focus, R.rand(2).zero?) if R.rand(3).zero?
  a.after(R.rand(0.02..1.2), &again)
end
begin
  app = Obentou::App.new(c, hidden: true)
  app.after(R.rand(0.0..1.5), &again)
  status = app.run
  early = now.() < stop
  warn "#{early ? "EARLY" : "ok"} #{seed} status=#{status} after #{(now.() - start).round(2)}"
  if early
    s = app.instance_variable_get(:@session)
    warn s.inspect[0, 300], app.terminal.screen.lines.map { |l| l.text.rstrip }.join("\n")
  end
rescue Exception => e
  warn "FAIL #{seed} #{e.full_message(highlight: false)}"
ensure
  system("tmux", "-L", sock, "kill-server", err: File::NULL)
end
