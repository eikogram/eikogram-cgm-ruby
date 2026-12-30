# frozen_string_literal: true

module Eikogram
  module Cgm
    # The embedded WebCGM 2.1 conformance lens: profile diagnostics over the
    # typed CGM model, rendered as lens_core diagnostics v1.
    #
    # The lens is a read-only view over the CGM model: it accepts a parsed
    # +Document+ or metafile octets (binary or clear text) and reads the
    # elements through the format model; it never modifies the document. The
    # profile rules are the WebCGM engine (Eikogram::Cgm::WebCGM); the lens
    # adapts its typed report to the lens_core report model.
    #
    # lens_core loads with the lens, not with the gem: parsing and the typed
    # WebCGM report never load it.
    module Conform
      # Raised when the lens cannot produce a report (lens_core missing).
      class Error < StandardError; end

      autoload :Validator, "eikogram/cgm/conform/validator"
      autoload :LensReport, "eikogram/cgm/conform/lens_report"
      autoload :LensCitations, "eikogram/cgm/conform/lens_citations"

      class << self
        # Validate a CGM metafile against the WebCGM 2.1 profile and return a
        # +LensCore::Report+.
        #
        # +input+ is a +Document+ or the metafile octets (binary or clear
        # text). +timestamp+ is caller-supplied and never defaulted.
        def validate(input, timestamp: nil)
          Validator.call(input, timestamp: timestamp)
        end

        # Validate the CGM metafile stored at +file_path+ against the WebCGM
        # 2.1 profile and return a +LensCore::Report+. The file is read as
        # binary octets; +timestamp+ is caller-supplied and never defaulted.
        def validate_file(file_path, timestamp: nil)
          validate(File.binread(file_path), timestamp: timestamp)
        end
      end
    end
  end
end
