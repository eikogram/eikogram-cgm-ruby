# frozen_string_literal: true

begin
  require "lens_core"
rescue LoadError => e
  raise Eikogram::Cgm::Conform::Error,
        "Eikogram::Cgm.validate requires lens_core: #{e.message}"
end

module Eikogram
  module Cgm
    module Conform
      # Adapts the internal WebCGM profile findings to LensCore diagnostics v1.
      module LensReport
        # The name of the producing gem, as the report's producer carries it.
        PRODUCER_NAME = "eikogram-cgm"

        # The lens_core profile id of the one shipped profile.
        PROFILE_ID = "webcgm-2.1"

        class << self
          def call(validation_report, timestamp: nil)
            citations = LensCitations.profile
            LensCore::Report.new(
              producer: producer,
              profile: LensCore::Profile.new(id: PROFILE_ID,
                                             citations: citations),
              valid: validation_report.valid?, timestamp: timestamp,
              diagnostics: validation_report.diagnostics.map do |diagnostic|
                convert(diagnostic, citations)
              end
            )
          end

          private

          def producer
            LensCore::Producer.new(name: PRODUCER_NAME,
                                   version: Eikogram::Cgm::VERSION)
          end

          def convert(diagnostic, profile_citations)
            code = diagnostic.code.to_s
            LensCore::Diagnostic.new(
              severity: diagnostic.severity.to_s,
              kind: code,
              requirement_id: "webcgm.#{code}",
              message: utf8(diagnostic.message),
              citations: profile_citations,
              context: { "code" => code, "offset" => diagnostic.offset },
              location: location(diagnostic.offset),
            )
          end

          # The binary location of the offending element (byte 0 for the
          # document-level findings).
          def location(offset)
            LensCore::Location.binary(byte_offset: offset)
          end

          # Elements may carry binary strings; LensCore requires UTF-8 text.
          def utf8(value)
            value.dup.force_encoding(Encoding::UTF_8).scrub
          end
        end
      end
    end
  end
end
