require 'English'
require "test/unit"
require 'fileutils'

$LOAD_PATH << File.join(__dir__, '..', 'lib')
$LOAD_PATH << File.join(__dir__, '..', 'modules')

logdir = File.join(__dir__, '..', 'logs')
FileUtils.mkdir_p(logdir) unless File.exist?(logdir)

ENV['RACK_ENV'] = 'test'

# Make sure that tests put their temp files in a controlled location
# Clear temp file before each test run
ENV['TMPDIR'] = 'test/tmp'
FileUtils.rm_f Dir.glob 'test/tmp/*.tmp'

require "mocha/test_unit"
require "rack/test"
require 'timeout'
require 'webmock/test_unit'

require 'smart_proxy_for_testing'
require 'provider_interface_validation/dhcp_provider'

include DhcpProviderInterfaceValidation

def hash_symbols_to_strings(hash)
  Hash[hash.collect { |k, v| [k.to_s, v] }]
end

::Proxy::Settings::SETTINGS_PATH = File.join(__dir__, 'settings.yml.test')

# Starts up a real smart proxy instance under Falcon
# Use sparingly.  API tests should use rack-test etc.
module Proxy::IntegrationTestCase
  include Proxy::Log

  def setup
    WebMock.allow_net_connect!
  end

  def launch(protocol: 'https', plugins: [], settings: {})
    # Pin tls_ciphers to OpenSSL defaults unless a test overrides it, so HTTPS
    # integration tests don't depend on the host's crypto-policies/OpenSSL
    # combination (tests shouldn't rely on where they happen to run).
    default_settings = (protocol == 'https') ? { tls_ciphers: '' } : {}
    default_settings = default_settings.merge(settings)
    # Use a random available port for testing (Falcon can't bind to port 0)
    require 'socket'
    test_port = TCPServer.open(0) { |s| s.addr[1] }
    default_settings["#{protocol}_port"] = test_port
    @settings = Proxy::Settings::Global.new(default_settings)
    @t = Thread.new do
      launcher = Proxy::Launcher.new(@settings)
      app = launcher.public_send("#{protocol}_app", test_port, plugins)
      server = launcher.falcon_server(app, ['localhost'], test_port)

      # Run server in async reactor (using fibers)
      Async do
        server.run
      end
    end
    Timeout.timeout(2) do
      sleep(0.1) until can_connect?('localhost', @settings["#{protocol}_port"])
    end
  end

  def can_connect?(host, port)
    return false if port == 0

    TCPSocket.new(host, port).close
    true
  rescue Errno::ECONNREFUSED, Errno::EHOSTUNREACH
    false
  end

  def teardown
    WebMock.disable_net_connect!
    if @t
      Thread.kill(@t)
      @t.join(30)
    end
  end
end

class SmartProxyRootApiTestCase < Test::Unit::TestCase
  include Rack::Test::Methods

  def setup
    Proxy::LogBuffer::Buffer.instance.send(:reset)
  end

  def app
    Proxy::PluginInitializer.new(Proxy::Plugins.instance).initialize_plugins
    Proxy::RootV2Api.new
  end
end
