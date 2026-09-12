# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Escaped value paths' do
  let(:row) { { 'jobs' => { 'test.rb' => 2, 'test' => { 'rb' => 3 }, '*' => 5, 'test%2Erb' => 7 } } }
  let(:series) { Trifle::Stats::Series.new(at: [Time.utc(2026)], values: [row]) }

  it 'round-trips literal dots and stars through formatter-generated selectors' do
    expect(series.format.category(path: 'jobs.test\.rb')).to eq('jobs.test\.rb' => 2.0)
    expect(series.format.category(path: 'jobs.\*')).to eq('jobs.\*' => 5.0)
    expanded = series.format.category(path: 'jobs.*')
    expect(expanded['jobs.test\.rb']).to eq(2.0)
    expect(expanded['jobs.\*']).to eq(5.0)
    expect(expanded['jobs.test%2Erb']).to eq(7.0)
    expanded.each_key { |path| expect(Trifle::Stats::Path.wildcard?(path)).to be(false) }
  end

  it 'supports literal stars in expression inputs and outputs without changing multiplication' do
    series.transpond.expression(paths: ['jobs.test\.rb', 'jobs.\*'], expression: 'a * b', response: 'result.\*\.rb')
    expect(series.series[:values][0].dig('result', '*.rb')).to eq(10)
    %w[jobs.* jobs.test*rb].each do |path|
      expect { series.transpond.expression(paths: [path], expression: 'a', response: 'result') }.to raise_error(ArgumentError, /Wildcard/)
    end
    expect { series.transpond.expression(paths: ['jobs.\*'], expression: 'a', response: 'result.*') }.to raise_error(ArgumentError, /Wildcard/)
  end

  it 'sums equivalent buffered spellings and preserves distinct literal/nested fields' do
    driver = Trifle::Stats::Driver::Process.new
    key = Trifle::Stats::Nocturnal::Key.new(key: 'escaped', granularity: '1h', at: Time.utc(2026))
    buffer = Trifle::Stats::Buffer.new(driver: driver, aggregate: true, async: false, size: 100)
    begin
      buffer.inc(keys: [key], values: { 'jobs.test\.rb' => 2, 'jobs.test.rb' => 3, 'jobs.*' => 5 })
      buffer.inc(keys: [key], values: { 'jobs' => { 'test\.rb' => 7, 'test' => { 'rb' => 11 }, '\*' => 13 } })
      buffer.flush!
      expect(driver.get(keys: [key])).to eq([{ 'jobs' => { 'test.rb' => 9, 'test' => { 'rb' => 14 }, '*' => 18 } }])
    ensure
      buffer.shutdown!
    end
  end

  it 'does not decode keys inside opaque array leaf payloads' do
    packer = Trifle::Stats::Driver::Process
    input = { 'status\.items' => [{ 'test%2Erb' => '%2E' }] }
    expect(packer.unpack(hash: packer.pack(hash: input))).to eq('status.items' => [{ 'test%2Erb' => '%2E' }])
  end
end
