# frozen_string_literal: true

# Clear-text metafiles (ISO/IEC 8632-4) for the specifications. The sample
# is the hand-written metafile of the reference test suite; the malformed
# inputs exercise each clear-text fault with its byte offset.
module ClearTextFixtures
  METAFILES = %i[sample precision_eight precision_sixteen real_vdc
                 comments_and_escapes extended].freeze

  module_function

  def sample
    <<~TEXT
      % a hand-written clear-text metafile %
      begmf 'sample';
      mfversion 1;
      mfdesc 'Murphy''s Law: "If it can go wrong, it will."';
      colourprecision 8;
      vdctype INTEGER;
      integerprecision 16;
      indexprecision 16;
      realprec FIXED 16 16;
      begpic "P";
      colrmode DIRECT;
      vdcext (0,0) (200,100);
      linewidthmode ABSOLUTE;
      edgewidthmode ABSOLUTE;
      begpicbody;
      linecolour 255,0,0;
      linewidth 3;
      linetype 1;
      % point lists: parenthesized and unparenthesized forms are equivalent %
      line (10,10) (50,10) (50,40);
      polygon (20,10),(60,10),(60,50),(20,50);
      interiorstyle SOLID;
      fillcolour 0 255 0;
      edgevis ON;
      edgecolour 0,0,255;
      edgewidth 2;
      edgetype 1;
      rect 100 20 160 70;
      circle (100,50) 10;
      ellipse (150,50) (170,50) (150,60);
      textcolour 0,0,0;
      charheight 12;
      charori (0,1) (1,0);
      textalign LEFT, BASE, 0.0, 0.0;
      textpath RIGHT;
      text (10,90) FINAL 'hi';
      endpic;
      endmf;
    TEXT
  end

  def precision_eight
    "BEGMF 'p';\nVDCINTEGERPREC 8;\nLINE 1,2,3,4;\nENDMF;\n"
  end

  def precision_sixteen
    "BEGMF 'p';\nVDCINTEGERPREC 16;\nLINE 1,2,3,4;\nENDMF;\n"
  end

  def real_vdc
    "BEGMF 'r';\nVDCTYPE REAL;\nBEGPIC 'P';\nCOLRMODE DIRECT;\n" \
      "VDCEXT (0,0) (10.5,4.25);\nBEGPICBODY;\nLINECOLOUR 10 20 30;\n" \
      "LINEWIDTH 1.5;\nLINE (1.5,1.5) (8.25,2.5);\nENDPIC;\nENDMF;\n"
  end

  def comments_and_escapes
    "BEG_MF 'x'; % comment % \n" \
      "MFVER$SION 16#1;\n" \
      "BEGPIC 'p'; % multi\nline comment\n %\n" \
      "COLRMODE DIRECT;\n" \
      "VDCEXT 0,0,~ \n 10,10;\n" \
      "BEGPICBODY;\n" \
      "LINE (0,0) (1,~ \n 1);\n" \
      "TEXT (2,2) FINAL 'a~~b~'c';\n" \
      "ENDPIC;\n" \
      "ENDMF;"
  end

  # The rest of the inventory, including packed rows in both colour modes
  # and a second picture that restores the default modes and VDC width.
  def extended
    <<~CGM
      BEGMF 'extended'; MFVERSION 4; NOOP;
      COLRINDEXPREC 8; MAXCOLRINDEX 255; COLRVALUEEXT 0 0 0 255 255 255;
      MFELEMLIST 'DrawingPlus, line TEXT'; NAMEPREC 16;
      BEGMFDEFAULTS; LINETYPE 2; ENDMFDEFAULTS;
      FONTLIST 'A' 'B'; CHARSETLIST STD94 'A'; CHARCODING EXTD8BIT;
      MAXVDCEXT -10 -10 100 100; SEGPRIEXT 0 255; COLRMODEL 1;
      COLRCALIB 'cal'; FONTPROP 'prop'; GLYPHMAP 'map';
      SYMBOLLIBLIST 'lib1' 'lib2'; PICDIR 'dir';
      BEGPIC 'indexed'; SCALEMODE METRIC .25; MARKERSIZEMODE ABS;
      DEVVP 0 0 10 10; DEVVPMODE FRACTION; DEVVPMAP FORCED CENTER TOP;
      LINEREP 1 2 .5 3; MARKERREP 2 3 1 4; TEXTREP 1 2 CHAR 0 1 5;
      FILLREP 1 PAT 6 2 1; EDGEREP 1 2 1.5 7;
      INTSTYLEHATCH 1 2; INTSTYLEGEOPAT 3 4;
      PATTABLE 1 3 2 2 0 1 2 3 2 1;
      BEGPICBODY; VDCINTEGERPREC 8; VDCREALPREC FLOATING 8 23;
      AUXCOLR 3; TRANSPARENCY OFF; CLIPRECT 0 0 10 10; CLIP ON;
      LINECLIPMODE ON; MARKERCLIPMODE OFF; EDGECLIPMODE ON;
      NEWREGION 0 0 5 5; SAVEPRIMCONT; RESPRIMCONT;
      BEGSEG 1; BEGFIG; BEGCOMPOLINE;
      INCRDISJTLINE 1 2 -1 3; ENDCOMPOLINE; ENDFIG; ENDSEG;
      BEGSYMBOLINSTANCE 2; INCRMARKER 1 2 3 4; ENDSYMBOLINSTANCE;
      BEGAPS 'button' 'grobject' STLIST; APSATTR 'name' 'Button';
      BEGAPSBODY; RECT (1,1) (5,5); ENDAPS;
      BEGCOMPOTEXTPATH; RESTRTEXT 10 5 0 0 NOTFINAL 'A';
      APNDTEXT 1 2 FINAL 'B'; ENDCOMPOTEXTPATH;
      INCRPOLYGONSET 1 1 VIS 2 0 INVIS 0 2 CLOSEVIS;
      CELLARRAY 0 0 2 2 2 0 2 2 4 0 1 2 3; GDP 1 0 0 2 3;
      ARC3PT 1 0 0 1 -1 0; ARC3PTCLOSE 1 0 0 1 -1 0 CHORD;
      ARCCTR 0 0 1 0 0 1 2; ARCCTRCLOSE 0 0 1 0 0 1 2 PIE;
      ELLIPARC 0 0 2 0 0 1 1 0 0 1;
      ELLIPARCCLOSE 0 0 2 0 0 1 1 0 0 1 CHORD;
      LINEINDEX 1; MARKERINDEX 2; MARKERTYPE 1; MARKERSIZE 3; MARKERCOLR 4;
      TEXTINDEX 1; TEXTFONTINDEX 2; TEXTPREC STROKE; CHAREXPAN 1.5;
      CHARSPACE -.25; CHARSETINDEX 1; ALTCHARSETINDEX 2;
      FILLINDEX 1; HATCHINDEX 2; PATINDEX 3; EDGEINDEX 4;
      ESCAPE -42 'record'; MESSAGE ACTION 'msg'; APPLDATA 3 'app'; ENDPIC;
      BEGPIC 'direct'; COLRMODE DIRECT; BACKCOLR 255 255 255;
      BEGPICBODY; MARKERSIZE .5;
      CELLARRAY 0 0 256 256 256 0 1 2 3 (1,0,1) (0,1,0);
      ENDPIC; ENDMF;
    CGM
  end

  def malformed_cases
    [
      ["BEGMF 'unterminated;", :unterminated_string, 6],
      ["% unterminated comment", :unterminated_comment, 0],
      ["BEGMF 'x'", :missing_element_terminator, 0],
      ["NOSUCH 1;", :unknown_element, 0],
      ["BEGMF 'x'; LINE 1,2,3", :missing_element_terminator, 11],
      ["BEGMF 'x'; LINE 1,,2;", :omitted_parameter, 18],
      ["BEGMF 'x'; LINE (1,2,3);", :wrong_parameters, 21],
      ["BEGMF 'x'; LINE (1,2;", :wrong_parameters, 20],
      ["BEGMF 'x'; RECT 1,2,3,4,5;", :too_many_parameters, 24],
      ["BEGMF 'x'; INTEGERPREC 7;", :unsupported_precision, 23],
      ["BEGMF 'x'; LINE 1,;", :omitted_parameter, 18],
      ["BEGMF 'x'; @;", :unexpected_character, 11],
      ["BEGMF 'x'; TEXT 1,2,MAYBE '';", :unknown_enum_value, 20],
    ]
  end

  # The fixed seeds of the reference fuzz test.
  def fuzz_seeds
    [
      "", "BEGMF", "BEGMF '", "BEGMF 'x;", "\xff\xfe".b, "LINE (1,2);",
      "BEGMF 'x'; TEXT 0 0 FINAL 'a' ~", "% % %", "BEGMF 'x'; LINE (",
      "BEGMF 'x'; LINE )(", "BEGMF 'x'; COLOURPREC -1;",
      "BEGMF 'x'; REALPREC FIXED 999999999999999999999 1;"
    ]
  end

  # Deterministic pseudo-random byte inputs of the reference fuzz test.
  def random_inputs(count = 200)
    state = 0x1234_5678_9abc_def0
    Array.new(count) do
      length = state % 64
      bytes = +"".b
      length.times do
        state = ((state * 6_364_136_223_846_793_005) +
                 1_442_695_040_888_963_407) & 0xFFFF_FFFF_FFFF_FFFF
        bytes << ((state >> 33) & 0xFF)
      end
      bytes
    end
  end
end
