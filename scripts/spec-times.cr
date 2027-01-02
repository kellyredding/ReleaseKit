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
      @running = running = named(example.file, example.line, name)
      line("started", ::Time.utc.to_unix_ms / 1000.0, running)
    end

    # A dry run reports without having started, and so does an example declared
    # `pending`, whose body Crystal drops: it fails the check all the same.
    # marked-pending is two-stage's word for one that went pending partway.
    def report(result)
      if running = @running
        @running = nil
        word = case result.kind
               when .pending?       then "marked-pending"
               when .fail?, .error? then "failed"
               else                      "passed"
               end
        line(word, result.elapsed.try(&.total_seconds) || 0.0, running)
      elsif result.kind.pending?
        name = named(result.file, result.line, result.description)
        line("skipped", 0.0, "#{name} (pending, never run)")
      end
    end

    private def named(file, line, name) : String
      path = file.lchop(@folders[0]).lchop(@folders[1])
      "#{path}:#{line} #{name}".gsub(/[\t\r\n]/, ' ')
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
