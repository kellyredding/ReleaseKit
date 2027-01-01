require "../../vendor/ReleaseKit/scripts/update-forward"

# An app whose update and doctor are scripts/update-forward.cr's, which
# test/forwarder-crystal-spec builds against a vendored copy. Crystal ignores
# SIGPIPE as it starts; this blocks every signal too, as what started it may
# have, so the file has to undo both. What each EXAMPLE_TOOL_ variable asks for
# is in test/lib/forwarder-front-cases.sh, but for this front's own: PATHS, one
# more check, with ~ for the home folder in that text; GATHERED, its checks
# given to it rather than printed; AFTER, its step after the update saying what
# it was given.
every = uninitialized LibC::SigsetT
LibC.sigfillset(pointerof(every))
LibC.pthread_sigmask(LibC::SIG_SETMASK, pointerof(every), nil)

alias Check = ReleaseKit::DoctorCheck

def checks : Array(Check)
  return [] of Check if ENV["EXAMPLE_TOOL_MADE_NONE"]?
  if ENV["EXAMPLE_TOOL_SLOW"]?
    {0, 2}.each { |fd| LibC.fcntl(fd, LibC::F_SETFL, LibC.fcntl(fd, LibC::F_GETFL) | LibC::O_NONBLOCK) }
    puts
    STDOUT.flush
    sleep 300.milliseconds
  end
  text = ENV["EXAMPLE_TOOL_TEXT"]? || "the app's own check"
  made = [ENV["EXAMPLE_TOOL_OFF"]? ? Check.new(:off, text) : Check.new(:ok, text), Check.new(:warn, "the cache is large")]
  ENV["EXAMPLE_TOOL_PATHS"]?.try { |paths| made << Check.new(:info, ReleaseKit.tilde(paths)) }
  made
end

FORWARDER = ENV["EXAMPLE_TOOL_NO_CHECKS"]? ? ReleaseKit::Forwarder.new("Example Tool") : ReleaseKit::Forwarder.new("Example Tool", ->checks)

# Lets go of the app's mark that an update is under way.
STEP = %q(rm -f -- "$EXAMPLE_TOOL_MARK"
  [ -z "${EXAMPLE_TOOL_AFTER:-}" ] || echo "the step after: $1")

# Prints how the two signals are, once bash couldn't be started.
def go_on(status : Int32) : NoReturn
  action = uninitialized LibC::Sigaction
  LibC.sigaction(LibC::SIGPIPE, nil, pointerof(action))
  blocked = uninitialized LibC::SigsetT
  LibC.pthread_sigmask(LibC::SIG_SETMASK, nil, pointerof(blocked))
  puts "SIGPIPE #{action.sa_sigaction.pointer.address == 1 ? "ignored" : "not ignored"}, " \
       "SIGUSR2 #{LibC.sigismember(pointerof(blocked), LibC::SIGUSR2) == 1 ? "blocked" : "not blocked"}"
  exit status
end

if ENV["EXAMPLE_TOOL_GATHERED"]?
  gathered = IO::Memory.new
  status = FORWARDER.own_checks(ARGV, gathered)
  puts "gathered #{gathered.to_s.lines.size} lines"
else
  status = FORWARDER.own_checks(ARGV)
end
exit status if status
ENV["EXAMPLE_TOOL_SAYS"]?.try { |text| STDOUT.print text; STDERR.print text }
File.delete(Process.executable_path.not_nil!) if ENV["EXAMPLE_TOOL_GONE"]?
case ARGV.first?
when "update"
  ENV["EXAMPLE_TOOL_MARK"] = "#{ENV["HOME"]}/.example-tool/installing"
  go_on FORWARDER.update(ARGV.skip(1), after: STEP)
when "doctor"
  go_on FORWARDER.doctor(ARGV.skip(1))
when "doctor-made-none"
  ENV["EXAMPLE_TOOL_MADE_NONE"] = "1"
  go_on FORWARDER.doctor(ARGV.skip(1))
when "doctor-no-list"
  go_on ReleaseKit::Forwarder.new("Example Tool").doctor(ARGV.skip(1))
else
  puts "example-tool: a stand-in app whose update and doctor forward"
end
