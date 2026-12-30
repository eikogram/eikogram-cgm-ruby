#!/usr/bin/env ruby
# frozen_string_literal: true

# Measures the shipped WebCGM 2.1 profile from the library itself.
#
# Output is deterministic JSON (no timestamps, sorted keys). The committed
# data/conformance_metrics.json is this script's output; the spec suite fails
# when the committed file and a fresh measurement differ.
#
# Measures, for the single shipped profile (webcgm-2.1):
#
#   rules         Typed diagnostic codes of the profile
#                 (Eikogram::Cgm::WebCGM::DiagnosticCode::ALL); each is one
#                 requirement id webcgm.<code>.
#   registered    Codes the shipped validator emits: DiagnosticCode constants
#                 referenced by Eikogram::Cgm::WebCGM::Validator.
#   fixtures      Expected-verdict validation fixtures under
#                 spec/fixtures/conform/profiles/<profile>: none shipped, so
#                 null.

require "json"
require_relative "../lib/eikogram/cgm"

module ConformanceMetrics
  ROOT = File.expand_path("..", __dir__).freeze
  SCHEMA = 1
  SOURCE = "https://github.com/eikogram/eikogram-cgm-ruby"
  PROFILE = "webcgm-2.1"
  WEBCGM_VALIDATOR = File.join(
    ROOT, "lib/eikogram/cgm/webcgm.rb"
  ).freeze

  DEFINITIONS = {
    "rules" => "Declared requirement rules of the WebCGM 2.1 profile: " \
               "the typed diagnostic codes of " \
               "Eikogram::Cgm::WebCGM::DiagnosticCode::ALL, each one " \
               "requirement id webcgm.<code>.",
    "registered_percent" => "Percentage of the profile's declared " \
                            "diagnostic codes that the shipped validator " \
                            "emits: codes referenced as a DiagnosticCode " \
                            "constant by Eikogram::Cgm::WebCGM::Validator.",
    "fixture_pass_percent" => "Percentage of the profile's validation " \
                              "fixtures under spec/fixtures/conform/" \
                              "profiles that receive the expected verdict: " \
                              "a valid fixture validates with no errors, " \
                              "an invalid fixture validates with at least " \
                              "one error. Null when the profile ships no " \
                              "fixture corpus.",
  }.freeze

  module_function

  def build
    {
      "schema" => SCHEMA,
      "source" => SOURCE,
      "generated_by" => "script/conformance_metrics.rb",
      "definitions" => DEFINITIONS,
      "profiles" => [measure],
    }
  end

  def measure
    codes = Eikogram::Cgm::WebCGM::DiagnosticCode::ALL
    emitted = emitted_codes(codes)
    {
      "profile" => PROFILE,
      "description" => "WebCGM 2.1 profile (W3C Recommendation 17 December " \
                       "2008) over the typed CGM model",
      "specification" => Eikogram::Cgm::Conform::LensCitations::WEBCGM_URI,
      "fixtures" => nil,
    }.merge(counts(codes, emitted))
  end

  def counts(codes, emitted)
    {
      "rules" => codes.size,
      "registered" => emitted.size,
      "registered_percent" => percent(emitted.size, codes.size),
    }
  end

  def emitted_codes(codes)
    body = File.read(WEBCGM_VALIDATOR)[/class Validator.*/m].to_s
    codes.select { |code| body.include?("DiagnosticCode::#{code.to_s.upcase}") }
  end

  def percent(part, whole)
    return 0.0 if whole.zero?

    (100.0 * part / whole).round(1)
  end

  def canonical(value)
    case value
    when Hash then value.keys.sort.to_h { |key| [key, canonical(value[key])] }
    when Array then value.map { |item| canonical(item) }
    else value
    end
  end

  def json
    @json ||= "#{JSON.pretty_generate(canonical(build))}\n"
  end
end

if $PROGRAM_NAME == __FILE__
  File.write(ARGV.fetch(0), ConformanceMetrics.json) if ARGV[0]
  puts ConformanceMetrics.json unless ARGV[0]
end
