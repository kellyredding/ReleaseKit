# The update and doctor of an app whose program is Crystal, each handed to the
# releasekit-update beside it through ReleaseKit's own forwarder (README.md,
# "A Crystal program"), as the library ReleaseForward does for a Swift one.
# Requiring it runs nothing.
module ReleaseKit
  # One of an app's own checks, for its doctor. Only Off makes the doctor exit
  # other than 0.
  record DoctorCheck, level : Level, text : String do
    enum Level
      Ok
      Info
      Warn
      Off
    end

    # ReleaseKit's line form, which `doctor --json` is read from. Always one
    # line: a second could read as a check of its own.
    def line : String
      "#{level.to_s.downcase.ljust(4)} #{text.scrub.strip.gsub(/\s*\R\s*/, " ")}"
    end
  end

  # ~ for the home folder in TEXT, as ReleaseKit's own doctor prints it: HOME as
  # given or with its links resolved, and only as a whole path.
  def self.tilde(text : String) : String
    home = ENV["HOME"]?.try(&.rstrip('/'))
    return text unless home && home.starts_with?('/')
    homes = [home]
    homes << File.realpath(home) if File.directory?(home)
    paths = homes.join('|') { |path| Regex.escape(path) }
    # Not after what may end a folder's name: a backup's copy of HOME isn't HOME.
    text.scrub.gsub(/(?<![\p{L}\p{M}\p{N}._~\/)-])(?:#{paths})(?=\/|$|[\n,;:)'"])/, "~")
  end

  class Forwarder
    # The word bash comes back to the program with for its own checks,
    # ReleaseKit's status after it.
    private ENTRY = "doctor-own-checks"

    private SCRIPT  = {{ read_file("#{__DIR__}/update-forward.sh") }}
    private NO_BASH = {{ read_file("#{__DIR__}/update-forward-no-bash.txt") }}

    # `app` is the name ReleaseKit's lines give the app: its RK_DISPLAY_NAME, or
    # else its RK_TOOL. A program with `checks` calls `own_checks` before it
    # reads its arguments itself.
    def initialize(@app : String, @checks : (-> Array(DoctorCheck))? = nil)
    end

    # Becomes bash, which runs the update with `words`, the ones after the
    # command, as they are, and then `after`, a step of the app's own in bash:
    # once the helper has ended, $1 its status, or when none started, $1
    # not-started. It reads what it needs from the environment, never from words
    # spliced into it. Returns 1, having said so, only when bash can't start.
    def update(words : Array(String), after : String? = nil) : Int32
      step = after ? "rk_after_update() {\n#{after}\n}\n" : ""
      become(step + SCRIPT, ["update"], words)
    end

    # Becomes bash, which runs ReleaseKit's checks with `words` and then comes
    # back for the program's own. Returns as `update` does.
    def doctor(words : Array(String)) : Int32
      become(SCRIPT, @checks ? ["doctor", "--own-checks", ENTRY] : ["doctor"], words)
    end

    # Prints the program's own checks when `arguments` are what bash comes back
    # with, and returns the status to exit with. Nil for any other command.
    def own_checks(arguments : Array(String), output : IO = STDOUT) : Int32?
      return unless (checks = @checks) && arguments.first? == ENTRY
      made = checks.call
      made = [DoctorCheck.new(:off, "#{@app}'s own checks printed no checks")] if made.empty?
      output.puts
      made.each { |check| output.puts check.line }
      status = arguments[1]?.try(&.to_i?) || 1
      status == 0 && made.any?(&.level.off?) ? 1 : status
    end

    private def become(script : String, command : Array(String), words : Array(String)) : Int32
      program = Process.executable_path || PROGRAM_NAME
      # An exec drops what is still buffered. What can't be written stops nothing.
      {STDOUT, STDERR}.each do |io|
        io.flush
      rescue IO::Error
      end
      # It keeps the signals this thread blocks, as whatever started the app may
      # have, and an ignored SIGPIPE, as Crystal ignores it, and bash can undo
      # neither: the helper and its installer would never end at one.
      none = uninitialized LibC::SigsetT
      blocked = uninitialized LibC::SigsetT
      LibC.sigemptyset(pointerof(none))
      LibC.pthread_sigmask(LibC::SIG_SETMASK, pointerof(none), pointerof(blocked))
      on_pipe = LibC.signal(LibC::SIGPIPE, LibC::SIG_DFL)
      begin
        Process.exec("/bin/bash", ["-c", script, "releasekit-forward"] + command + [@app, program] + words)
      rescue IO::Error # File::Error is one
        LibC.signal(LibC::SIGPIPE, on_pipe)
        LibC.pthread_sigmask(LibC::SIG_SETMASK, pointerof(blocked), nil)
        begin
          STDERR.print NO_BASH % @app
        rescue IO::Error
        end
        1
      end
    end
  end
end
