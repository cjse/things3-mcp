# frozen_string_literal: true

require 'spec_helper'
require 'open3'
require 'tmpdir'

RSpec.describe 'puma.rb' do
  it 'listens on localhost, on the PORT from .env' do
    script = <<~RUBY
      require 'puma'
      require 'puma/configuration'
      config = Puma::Configuration.new(config_files: ['#{File.expand_path('../puma.rb', __dir__)}'])
      config.clamp
      puts config.options[:binds]
    RUBY
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, '.env'), "PORT=9555\n")
      output, status = Open3.capture2e({ 'PORT' => nil }, RbConfig.ruby, '-e', script, chdir: dir)
      expect(status).to be_success, output
      expect(output.lines(chomp: true)).to eq(['tcp://127.0.0.1:9555'])
    end
  end
end
