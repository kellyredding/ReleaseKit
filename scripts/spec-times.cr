# Compiled by bin/spec-split into a Crystal app's spec program, last, so the
# app's files require "spec" first: what each example took, a line an event in
# the file RK_TESTS_FILE names (bin/two-stage's head). Written as each starts and
# ends, since a stopped process writes no report.
require "spec"

module ReleaseKit
  class SpecTimes < ::Spec::Formatter
    @running : String?

    def initialize(@file : ::File)
      super(::Spec.cli)
      # Taken before any spec can change folder.
      @folders = {::File.realpath(::Dir.current) + "/", ::Dir.current + "/"}
    end

    def started(example : ::Spec::Example) : Nil
      name = example.description
      group = example.parent
      while group.is_a?(::Spec::ExampleGroup)
        name = "#{group.description} #{name}"
        group = group.parent
      end
      path = example.file.lchop(@folders[0]).lchop(@folders[1])
      @running = running = "#{path}:#{example.line} #{name}".gsub(/[\t\r\n]/, ' ')
      line("started", ::Time.utc.to_unix_ms / 1000.0, running)
    end

    # Only of an example that started: a dry run and a pending one with no body
    # report without. One pending partway is no skip, which would fail the check.
    def report(result)
      return unless running = @running
      @running = nil
      word = result.kind.fail? || result.kind.error? ? "failed" : "passed"
      line(word, result.elapsed.try(&.total_seconds) || 0.0, running)
    end

    # One write a line: the processes share the file.
    private def line(word, seconds, name) : Nil
      @file.write("#{word}\t#{seconds.round(3)}\t#{name}\n".to_slice)
    end
  end
end

# Taken out of the environment, so nothing a spec starts writes there too.
if (path = ENV.delete("RK_TESTS_FILE")) && !path.empty?
  file = File.open(path, "a")
  file.sync = true
  times = ReleaseKit::SpecTimes.new(file)
  Spec.cli.add_formatter(times)
  Spec.around_each do |example|
    times.started(example.example)
    example.run
  end
end
