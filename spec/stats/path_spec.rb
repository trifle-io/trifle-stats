# frozen_string_literal: true

require 'rspec'
require 'json'
require 'trifle/stats/path'
require 'trifle/stats/path/codec'
require 'trifle/stats/mixins/packer'

RSpec.describe Trifle::Stats::Path do
  fixtures = JSON.parse(File.read(File.expand_path('../fixtures/stats-paths-v1.json', __dir__)))

  fixtures.fetch('path_cases').each do |fixture|
    it "implements the path contract: #{fixture.fetch('name')}" do
      parsed = described_class.parse(fixture.fetch('input'))
      expect(parsed.map { |part| part.to_h.transform_keys(&:to_s) }).to eq(fixture.fetch('segments'))
      expect(described_class.render(parsed)).to eq(fixture.fetch('rendered'))
      expect(described_class.segments(fixture.fetch('input'), syntax: :legacy)).to eq(fixture.fetch('legacy'))
      expect(described_class.wildcard?(fixture.fetch('input'))).to eq(
        fixture.fetch('segments').any? { |part| part.fetch('unescaped_star') }
      )

      names = parsed.map(&:value)
      expect(described_class.segments(described_class.join(names))).to eq(names)
    end
  end

  fixtures.fetch('codec_cases').each do |fixture|
    it "round-trips the codec: #{fixture.fetch('literal').inspect}" do
      expect(described_class::Codec.encode(fixture.fetch('literal'))).to eq(fixture.fetch('encoded'))
      expect(described_class::Codec.decode(fixture.fetch('encoded'))).to eq(fixture.fetch('literal'))
    end
  end

  fixtures.fetch('packing_cases').each do |fixture|
    it "implements the packing contract: #{fixture.fetch('name')}" do
      packer = Class.new { include Trifle::Stats::Mixins::Packer }
      expect(packer.pack(hash: fixture.fetch('input'))).to eq(fixture.fetch('storage'))
      expect(packer.unpack(hash: fixture.fetch('storage'))).to eq(fixture.fetch('logical'))
      expect(packer.pack(hash: described_class.escape_keys(fixture.fetch('logical')))).to eq(fixture.fetch('storage'))
      expect(packer.pack(hash: packer.pack_tree(hash: fixture.fetch('logical')))).to eq(fixture.fetch('storage'))

      stored_tree = fixture.fetch('storage').inject({}) do |acc, (path, value)|
        nested = path.split('.').reverse.inject(value) { |child, key| { key => child } }
        packer.deep_merge(acc, nested)
      end
      expect(packer.decode_tree(stored_tree)).to eq(fixture.fetch('logical'))
    end
  end

  it 'prepares decoded map keys for the path-shaped input API' do
    expect(described_class.escape_keys({ 'a.b' => { '*' => 3 } })).to eq({ 'a\\.b' => { '\\*' => 3 } })
  end

  it 'renders a wildcard-generated concrete star key as a literal selector' do
    path = described_class.join(['jobs', '*', 'count'])
    expect(path).to eq('jobs.\\*.count')
    expect(described_class.wildcard?(path)).to be(false)
  end
end
