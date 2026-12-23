# frozen_string_literal: true

require 'fileutils'
require 'json'

# A private copy of the fake thingscli, so a spec can read its calls and replace it.
class FakeThings
  SOURCE = File.join(__dir__, 'fake_thingscli')

  def initialize(dir)
    @path = File.join(dir, 'thingscli')
    install
  end

  def install
    FileUtils.cp(SOURCE, @path)
  end

  def uninstall
    FileUtils.rm(@path)
  end

  def native(timeout: 10)
    Things3Mcp::NativeServer.new(command: [@path, 'mcp'], timeout: timeout)
  end

  def calls
    log = "#{@path}.calls"
    File.exist?(log) ? File.readlines(log).map { |line| JSON.parse(line) } : []
  end

  # The executable stays the same, but no longer starts.
  def break_startup
    FileUtils.touch("#{@path}.broken")
  end

  # Replaces the executable, as a Things update does.
  def update
    updated = "#{@path}.new"
    File.write(updated, yield(File.read(@path)))
    FileUtils.chmod(0o755, updated)
    FileUtils.mv(updated, @path)
  end
end
