C ======================================================================
C  lepdf_interface.f  -- TWO-BEAM-SLOT version
C  ---------------------------------------------------------------------
C  Generalization of the validated single-grid LePDF reader to hold TWO
C  independent grids simultaneously (one per beam), so beam 1 and beam 2
C  can each carry a genuinely different LePDF set (e.g. mu- vs mu+, or
C  mu- vs a plain proton on the other beam where this module is simply
C  never queried for that leg).
C
C  Public interface:
C     CALL LEPDF_LOAD(IBEAM, FNAME)          IBEAM = 1 or 2
C     X = LEPDF_XF(IBEAM, IPDG, IHEL, X, Q)  returns x*f(x,Q)
C
C  Physics/format notes (verified earlier against the real public grid):
C   - grid stores x*f(x,Q), x OUTER loop / Q INNER loop in the data block
C   - public grid Q range starts ~9.94 GeV (a data-release limitation)
C   - antiparticle columns carry the OPPOSITE helicity tag to particles;
C     this flip is baked into LEPDF_COLUMN below.
C ======================================================================

      MODULE LEPDF_MOD
      IMPLICIT NONE
      SAVE

      INTEGER, PARAMETER :: NXMAX = 400
      INTEGER, PARAMETER :: NQMAX = 100
      INTEGER, PARAMETER :: NFMAX = 60
      INTEGER, PARAMETER :: NBEAMS = 2

      INTEGER :: LEPDF_NX(NBEAMS), LEPDF_NQ(NBEAMS), LEPDF_NF(NBEAMS)
      DOUBLE PRECISION :: LEPDF_X(NXMAX,NBEAMS)
      DOUBLE PRECISION :: LEPDF_Q(NQMAX,NBEAMS)
      DOUBLE PRECISION :: LEPDF_LX(NXMAX,NBEAMS)
      DOUBLE PRECISION :: LEPDF_LQ(NQMAX,NBEAMS)
      DOUBLE PRECISION :: LEPDF_XFG(NXMAX,NQMAX,NFMAX,NBEAMS)
      LOGICAL :: LEPDF_LOADED(NBEAMS) = .FALSE.
      DOUBLE PRECISION :: LEPDF_QMIN(NBEAMS), LEPDF_QMAX(NBEAMS)
      DOUBLE PRECISION :: LEPDF_XMIN(NBEAMS), LEPDF_XMAX(NBEAMS)

C     ------------------------------------------------------------------
C     Per-beam (PDG code, helicity) -> column map, built dynamically from
C     the grid file's own header rows 7 (PDG codes) and 8 (helicity tags)
C     at LEPDF_LOAD time. This replaces a fixed, hand-written column table
C     that silently assumed every grid shares one universal column layout
C     -- which breaks for any grid whose flavor content differs (e.g. a
C     5-flavour-scheme grid, which omits the top-quark columns and shifts
C     every subsequent column, including gluon/gamma/Z/W/Higgs, relative
C     to the 6-flavour-scheme layout). Reading the map from each file's
C     own header makes the lookup correct for whatever grid is actually
C     loaded, regardless of scheme or species.
C     LEPDF_COL_HEL already has the antiparticle charge-conjugation flip
C     (see LEPDF_BUILD_COLUMN_MAP) baked in, so LEPDF_COLUMN itself is a
C     plain, convention-free search.
C     ------------------------------------------------------------------
      INTEGER :: LEPDF_COL_PDG(NFMAX,NBEAMS)
      INTEGER :: LEPDF_COL_HEL(NFMAX,NBEAMS)

C     ------------------------------------------------------------------
C     SM parameters read from the grid's companion .info file (the
C     values actually used when the grid was computed). Populated by
C     LEPDF_READ_INFO, called automatically from LEPDF_LOAD. A value of
C     -1.0D0 means "not found in the .info file" (e.g. MTOP is absent
C     for a 5-flavour-scheme grid).
C     ------------------------------------------------------------------
      LOGICAL :: LEPDF_INFO_LOADED(NBEAMS) = .FALSE.
      DOUBLE PRECISION :: LEPDF_INFO_MMUON(NBEAMS), LEPDF_INFO_MTAU(NBEAMS)
      DOUBLE PRECISION :: LEPDF_INFO_MW(NBEAMS), LEPDF_INFO_MZ(NBEAMS)
      DOUBLE PRECISION :: LEPDF_INFO_MHIGGS(NBEAMS)
      DOUBLE PRECISION :: LEPDF_INFO_MCHARM(NBEAMS), LEPDF_INFO_MBOTTOM(NBEAMS)
      DOUBLE PRECISION :: LEPDF_INFO_MTOP(NBEAMS)
      DOUBLE PRECISION :: LEPDF_INFO_ALPHAS_MZ(NBEAMS)

C     Momentum-sum-rule rescale factor for the near-x=1 valence peak.
      INTEGER :: LEPDF_VALCOL1(NBEAMS), LEPDF_VALCOL2(NBEAMS)
      DOUBLE PRECISION :: LEPDF_RESCALE(NQMAX,NBEAMS)
      LOGICAL :: LEPDF_RESCALE_READY(NBEAMS)
      DOUBLE PRECISION :: LEPDF_CCOEF1(NQMAX,NBEAMS)
      DOUBLE PRECISION :: LEPDF_CCOEF2(NQMAX,NBEAMS)
      DOUBLE PRECISION, PARAMETER :: LEPDF_EPS_WINDOW = 1.0D-2
      DOUBLE PRECISION, PARAMETER :: LEPDF_EPS_BUMP   = 1.0D-2
C     Conservative cutoff: stop trusting the raw grid's continuum
C     interpolation here and beyond (see LEPDF_COMPUTE_RESCALE for why).
C     Settable via the run_card.dat parameter lepdf_xsafe (default
C     below matches the run_card default in banner.py); no longer a
C     compile-time PARAMETER so that LEPDF_SET_XSAFE (called from
C     setrun.f, before any grid is loaded) can override it per run.
      DOUBLE PRECISION, SAVE :: LEPDF_XSAFE = 0.99D0

      CONTAINS

C     ==================================================================
      SUBROUTINE LEPDF_SET_XSAFE(VAL)
C     Overrides the module-level LEPDF_XSAFE default. Must be called,
C     if at all, BEFORE LEPDF_LOAD for any beam: LEPDF_LOAD triggers
C     LEPDF_COMPUTE_RESCALE, which reads LEPDF_XSAFE while calibrating
C     the near-x=1 correction, so calling this afterward has no effect
C     on an already-loaded beam's calibration.
      IMPLICIT NONE
      DOUBLE PRECISION VAL
      LEPDF_XSAFE = VAL
      END SUBROUTINE LEPDF_SET_XSAFE

C     ==================================================================
      SUBROUTINE LEPDF_LOAD(IBEAM, FNAME)
C     Read a LePDF *_0000.dat grid file into memory, into slot IBEAM.
C     ==================================================================
      IMPLICIT NONE
      INTEGER IBEAM
      CHARACTER*(*) FNAME
      INTEGER IU, IX, IQ, IF, IOS
      CHARACTER*100000 LINE
      DOUBLE PRECISION ROWBUF(NFMAX)

      IF (IBEAM .LT. 1 .OR. IBEAM .GT. NBEAMS) THEN
         WRITE(*,*) 'LEPDF_LOAD ERROR: invalid beam index ', IBEAM
         STOP 1
      ENDIF

      IU = 46 + IBEAM
      OPEN(UNIT=IU, FILE=FNAME, STATUS='OLD', IOSTAT=IOS)
      IF (IOS .NE. 0) THEN
C        Fallback: MadGraph's madevent executable runs from a G*/
C        subdirectory one level below where the grid file is symlinked
C        (SubProcesses/P*/), so retry one directory up.
         OPEN(UNIT=IU, FILE='../'//TRIM(FNAME), STATUS='OLD',
     &        IOSTAT=IOS)
      ENDIF
      IF (IOS .NE. 0) THEN
         WRITE(*,*) 'LEPDF_LOAD ERROR: cannot open ', FNAME
         STOP 1
      ENDIF

      READ(IU,'(A)') LINE
      READ(IU,'(A)') LINE
      READ(IU,'(A)') LINE

      READ(IU,'(A)') LINE
      CALL PARSE_DBLE_LINE(LINE, LEPDF_X(1,IBEAM), LEPDF_NX(IBEAM),
     &     NXMAX)
      READ(IU,'(A)') LINE
      CALL PARSE_DBLE_LINE(LINE, LEPDF_Q(1,IBEAM), LEPDF_NQ(IBEAM),
     &     NQMAX)
      READ(IU,'(A)') LINE
      CALL COUNT_TOKENS(LINE, LEPDF_NF(IBEAM))
C     Line 7: ordinary PDG code per column. Line 8: raw file helicity tag
C     per column ('-','+','0'). Both are parsed into LEPDF_COL_PDG/
C     LEPDF_COL_HEL (the latter with the antiparticle flip applied) so
C     that LEPDF_COLUMN never has to assume a fixed layout -- see
C     LEPDF_BUILD_COLUMN_MAP below.
      READ(IU,'(A)') LINE
      CALL PARSE_PDG_LINE(LINE, LEPDF_COL_PDG(1,IBEAM),
     &     LEPDF_NF(IBEAM), NFMAX)
      READ(IU,'(A)') LINE
      CALL LEPDF_BUILD_COLUMN_MAP(IBEAM, LINE)

      DO IX = 1, LEPDF_NX(IBEAM)
         DO IQ = 1, LEPDF_NQ(IBEAM)
            READ(IU,'(A)') LINE
            CALL PARSE_ROW(LINE, ROWBUF, LEPDF_NF(IBEAM), NFMAX)
            DO IF = 1, LEPDF_NF(IBEAM)
               LEPDF_XFG(IX,IQ,IF,IBEAM) = ROWBUF(IF)
            ENDDO
         ENDDO
      ENDDO
      CLOSE(IU)

      DO IX = 1, LEPDF_NX(IBEAM)
         LEPDF_LX(IX,IBEAM) = LOG10(LEPDF_X(IX,IBEAM))
      ENDDO
      DO IQ = 1, LEPDF_NQ(IBEAM)
         LEPDF_LQ(IQ,IBEAM) = LOG10(LEPDF_Q(IQ,IBEAM))
      ENDDO
      LEPDF_XMIN(IBEAM) = LEPDF_X(1,IBEAM)
      LEPDF_XMAX(IBEAM) = LEPDF_X(LEPDF_NX(IBEAM),IBEAM)
      LEPDF_QMIN(IBEAM) = LEPDF_Q(1,IBEAM)
      LEPDF_QMAX(IBEAM) = LEPDF_Q(LEPDF_NQ(IBEAM),IBEAM)
      LEPDF_LOADED(IBEAM) = .TRUE.
      WRITE(*,*) 'LEPDF_LOAD: loaded beam', IBEAM, ' from ',
     &     TRIM(FNAME)
      WRITE(*,*) '  NX=',LEPDF_NX(IBEAM),' NQ=',LEPDF_NQ(IBEAM),
     &     ' NF=',LEPDF_NF(IBEAM)
      WRITE(*,*) '  x in [',LEPDF_XMIN(IBEAM),',',LEPDF_XMAX(IBEAM),']'
      WRITE(*,*) '  Q in [',LEPDF_QMIN(IBEAM),',',LEPDF_QMAX(IBEAM),
     &     '] GeV'

C     ------------------------------------------------------------------
C     Automatically read the companion .info file (same basename, with
C     the "_0000.dat" suffix replaced by ".info") for the SM parameters
C     actually used to compute this grid. Non-fatal if not found (older
C     installations / hand-picked filenames may not have one available),
C     since the physics fold itself does not require it.
C     ------------------------------------------------------------------
      CALL LEPDF_READ_INFO(IBEAM, FNAME)

      LEPDF_RESCALE_READY(IBEAM) = .FALSE.
      CALL LEPDF_COMPUTE_RESCALE(IBEAM)
      LEPDF_RESCALE_READY(IBEAM) = .TRUE.

      END SUBROUTINE LEPDF_LOAD

C     ==================================================================
      DOUBLE PRECISION FUNCTION LEPDF_XF_RAW(IBEAM, ICOL, X, Q)
C     Core bilinear (log10 x, log10 Q) interpolation of x*f for a given
C     column index directly (no PDG/helicity lookup, no rescale factor
C     applied). Factored out of LEPDF_XF so LEPDF_COMPUTE_RESCALE can use
C     the exact same interpolation the public LEPDF_XF will use, when
C     calibrating the rescale factor -- otherwise a coarse trapezoidal
C     sum over bare grid nodes and the interpolation MadEvent actually
C     samples from disagree exactly where it matters (the sharply peaked
C     near-x=1 region), and the rescale ends up over- or under-shooting.
      IMPLICIT NONE
      INTEGER IBEAM, ICOL
      DOUBLE PRECISION X, Q
      INTEGER IX, IQ
      DOUBLE PRECISION LX, LQ, TX, TQ, F00, F10, F01, F11

      LX = LOG10(X)
      LQ = LOG10(Q)
      CALL LOCATE(LEPDF_LX(1,IBEAM), LEPDF_NX(IBEAM), LX, IX)
      CALL LOCATE(LEPDF_LQ(1,IBEAM), LEPDF_NQ(IBEAM), LQ, IQ)
      IF (IX .LT. 1) IX = 1
      IF (IX .GE. LEPDF_NX(IBEAM)) IX = LEPDF_NX(IBEAM) - 1
      IF (IQ .LT. 1) IQ = 1
      IF (IQ .GE. LEPDF_NQ(IBEAM)) IQ = LEPDF_NQ(IBEAM) - 1

      TX = (LX-LEPDF_LX(IX,IBEAM)) /
     &     (LEPDF_LX(IX+1,IBEAM)-LEPDF_LX(IX,IBEAM))
      TQ = (LQ-LEPDF_LQ(IQ,IBEAM)) /
     &     (LEPDF_LQ(IQ+1,IBEAM)-LEPDF_LQ(IQ,IBEAM))

      F00 = LEPDF_XFG(IX  , IQ  , ICOL, IBEAM)
      F10 = LEPDF_XFG(IX+1, IQ  , ICOL, IBEAM)
      F01 = LEPDF_XFG(IX  , IQ+1, ICOL, IBEAM)
      F11 = LEPDF_XFG(IX+1, IQ+1, ICOL, IBEAM)

      LEPDF_XF_RAW = (1.D0-TX)*(1.D0-TQ)*F00 + TX*(1.D0-TQ)*F10
     &             + (1.D0-TX)*TQ*F01       + TX*TQ*F11
      RETURN
      END FUNCTION LEPDF_XF_RAW

C     ==================================================================
      SUBROUTINE LEPDF_COMPUTE_RESCALE(IBEAM)
C     Delta-function calibration for the near-x=1 valence lepton peak,
C     following EXACTLY the two conditions stated in Asadi, Homiller,
C     Radick & Yu (arXiv:2412.14235, Sec 3.1):
C       (1) total muon number, integrating over x and summing over ALL
C           muon and anti-muon components, is unity;
C       (2) total polarization (ratio of left- to right-handed muon
C           PDFs, SEPARATELY INTEGRATED over x) equals the polarization
C           of the original f_mu.
C     This is a NUMBER sum rule (integral of f, not x*f), and it only
C     involves the 4 muon-flavor columns (muL, muR, muLb, muRb) -- NOT
C     a momentum sum rule over all 59 species, and NOT a point-wise
C     ratio at any single x. Both were mistakes in an earlier version
C     of this routine; this rewrite follows the paper's own two
C     conditions literally.
C     The valence "bulk" integral (up to LEPDF_XSAFE) uses the SAME
C     fine interpolation (LEPDF_XF_RAW) MadEvent samples from, but
C     stops at LEPDF_XSAFE rather than continuing to x=1: extending it
C     further was found to interpolate INTO the grid's discretized
C     representation of the delta-function piece itself (the raw
C     tabulated value at x=1 is a large-but-finite proxy for a Dirac
C     delta, not a real function value), which manufactures spurious
C     extra area that grows with Q -- confirmed directly by the valence
C     integral increasing with Q when physically it must decrease.
C     ==================================================================
      IMPLICIT NONE
      INTEGER IBEAM
      INTEGER NX, NQ
      INTEGER IX, IQ, JCAND, BESTCAND, I, NFINE
      INTEGER CAND1(4), CAND2(4), ANTI1, ANTI2
      DOUBLE PRECISION PEAKVAL(4), BESTVAL
      DOUBLE PRECISION QVAL
      DOUBLE PRECISION XA, XB, XX, XXPREV, FVAL, FPREV, FINESUM
      DOUBLE PRECISION NUM_VAL1, NUM_VAL2, FVAL1, FVAL2
      DOUBLE PRECISION FPREV1, FPREV2, FINESUM1, FINESUM2
      DOUBLE PRECISION N_ANTI1, N_ANTI2, XF_SUM
      DOUBLE PRECISION TARGET_NUMBER, MISSING, RATIO_LR

      NX = LEPDF_NX(IBEAM)
      NQ = LEPDF_NQ(IBEAM)

C     Fixed column layout of the LePDF grid format (1-based):
C     eL=1 eR=2 nue=3 muL=4 muR=5 numu=6 taL=7 taR=8 nuta=9
C     eLb=10 eRb=11 nueb=12 muLb=13 muRb=14 numub=15 ...
C     (antiparticle index = particle index + 9, for indices 1-9)
      CAND1(1) = 1
      CAND2(1) = 2
      CAND1(2) = 10
      CAND2(2) = 11
      CAND1(3) = 4
      CAND2(3) = 5
      CAND1(4) = 13
      CAND2(4) = 14

      DO JCAND = 1, 4
         PEAKVAL(JCAND) = LEPDF_XFG(NX,1,CAND1(JCAND),IBEAM)
     &                   + LEPDF_XFG(NX,1,CAND2(JCAND),IBEAM)
      ENDDO
      BESTCAND = 1
      BESTVAL = PEAKVAL(1)
      DO JCAND = 2, 4
         IF (PEAKVAL(JCAND) .GT. BESTVAL) THEN
            BESTVAL = PEAKVAL(JCAND)
            BESTCAND = JCAND
         ENDIF
      ENDDO
      LEPDF_VALCOL1(IBEAM) = CAND1(BESTCAND)
      LEPDF_VALCOL2(IBEAM) = CAND2(BESTCAND)

C     Antiparticle partner columns of the detected valence pair (fixed
C     +/-9 offset per the layout above).
      IF (LEPDF_VALCOL1(IBEAM) .LE. 9) THEN
         ANTI1 = LEPDF_VALCOL1(IBEAM) + 9
         ANTI2 = LEPDF_VALCOL2(IBEAM) + 9
      ELSE
         ANTI1 = LEPDF_VALCOL1(IBEAM) - 9
         ANTI2 = LEPDF_VALCOL2(IBEAM) - 9
      ENDIF

      DO IQ = 1, NQ
         QVAL = LEPDF_Q(IQ,IBEAM)

C        Antiparticle partner columns: smooth, well-resolved (no
C        near-x=1 peak), so a plain grid-node trapezoidal NUMBER
C        integral (divide by x) over the full range is fine.
         XF_SUM = 0.0D0
         DO IX = 1, NX-1
            XF_SUM = XF_SUM + 0.5D0*(
     &           LEPDF_XFG(IX,  IQ,ANTI1,IBEAM)/LEPDF_X(IX,  IBEAM)
     &         + LEPDF_XFG(IX+1,IQ,ANTI1,IBEAM)/LEPDF_X(IX+1,IBEAM))
     &         * (LEPDF_X(IX+1,IBEAM)-LEPDF_X(IX,IBEAM))
         ENDDO
         N_ANTI1 = XF_SUM
         XF_SUM = 0.0D0
         DO IX = 1, NX-1
            XF_SUM = XF_SUM + 0.5D0*(
     &           LEPDF_XFG(IX,  IQ,ANTI2,IBEAM)/LEPDF_X(IX,  IBEAM)
     &         + LEPDF_XFG(IX+1,IQ,ANTI2,IBEAM)/LEPDF_X(IX+1,IBEAM))
     &         * (LEPDF_X(IX+1,IBEAM)-LEPDF_X(IX,IBEAM))
         ENDDO
         N_ANTI2 = XF_SUM

C        Valence pair "bulk" NUMBER integral (divide by x), fine
C        interpolation up to LEPDF_XSAFE, tracked separately per column.
         NUM_VAL1 = 0.0D0
         NUM_VAL2 = 0.0D0
C        Segment 1: log-spaced, xmin to 0.9
         XA = LEPDF_XMIN(IBEAM)
         XB = 0.9D0
         NFINE = 400
         FINESUM1 = 0.0D0
         FINESUM2 = 0.0D0
         DO I = 0, NFINE
            XX = XA * (XB/XA)**(DBLE(I)/DBLE(NFINE))
            FVAL1 = LEPDF_XF_RAW(IBEAM,LEPDF_VALCOL1(IBEAM),XX,QVAL)/XX
            FVAL2 = LEPDF_XF_RAW(IBEAM,LEPDF_VALCOL2(IBEAM),XX,QVAL)/XX
            IF (I .GT. 0) THEN
               FINESUM1 = FINESUM1+0.5D0*(FVAL1+FPREV1)*(XX-XXPREV)
               FINESUM2 = FINESUM2+0.5D0*(FVAL2+FPREV2)*(XX-XXPREV)
            ENDIF
            XXPREV = XX
            FPREV1 = FVAL1
            FPREV2 = FVAL2
         ENDDO
         NUM_VAL1 = NUM_VAL1 + FINESUM1
         NUM_VAL2 = NUM_VAL2 + FINESUM2
C        Segment 2: uniform, 0.9 to LEPDF_XSAFE (stop here -- see header)
         XA = 0.9D0
         XB = LEPDF_XSAFE
         NFINE = 3000
         FINESUM1 = 0.0D0
         FINESUM2 = 0.0D0
         DO I = 0, NFINE
            XX = XA + (XB-XA)*DBLE(I)/DBLE(NFINE)
            FVAL1 = LEPDF_XF_RAW(IBEAM,LEPDF_VALCOL1(IBEAM),XX,QVAL)/XX
            FVAL2 = LEPDF_XF_RAW(IBEAM,LEPDF_VALCOL2(IBEAM),XX,QVAL)/XX
            IF (I .GT. 0) THEN
               FINESUM1 = FINESUM1+0.5D0*(FVAL1+FPREV1)*(XX-XXPREV)
               FINESUM2 = FINESUM2+0.5D0*(FVAL2+FPREV2)*(XX-XXPREV)
            ENDIF
            XXPREV = XX
            FPREV1 = FVAL1
            FPREV2 = FVAL2
         ENDDO
         NUM_VAL1 = NUM_VAL1 + FINESUM1
         NUM_VAL2 = NUM_VAL2 + FINESUM2

C        Condition (1): net muon number = 1 exactly ->
C          (NUM_VAL1+c1) + (NUM_VAL2+c2) - N_ANTI1 - N_ANTI2 = 1
         TARGET_NUMBER = 1.0D0 + N_ANTI1 + N_ANTI2
         MISSING = TARGET_NUMBER - NUM_VAL1 - NUM_VAL2
         IF (MISSING .LT. 0.0D0) MISSING = 0.0D0

C        Condition (2): preserve the bulk's own separately-integrated
C        L/R ratio when adding the missing piece, i.e.
C          (NUM_VAL1+c1)/(NUM_VAL2+c2) = NUM_VAL1/NUM_VAL2  =>  c1=R*c2
C        with R = NUM_VAL1/NUM_VAL2 (an INTEGRATED ratio, not a
C        point-wise one).
         IF (NUM_VAL2 .GT. 0.0D0) THEN
            RATIO_LR = NUM_VAL1 / NUM_VAL2
         ELSE
            RATIO_LR = 1.0D0
         ENDIF
         LEPDF_CCOEF1(IQ,IBEAM) = MISSING * RATIO_LR/(1.0D0+RATIO_LR)
         LEPDF_CCOEF2(IQ,IBEAM) = MISSING * 1.0D0/(1.0D0+RATIO_LR)
C        Old multiplicative-rescale array kept populated (unused by
C        LEPDF_XF now) purely so other code referencing it still runs.
         LEPDF_RESCALE(IQ,IBEAM) = 1.0D0
      ENDDO

      WRITE(*,*) 'LEPDF_COMPUTE_RESCALE: beam', IBEAM,
     &   ' valence cols=', LEPDF_VALCOL1(IBEAM), LEPDF_VALCOL2(IBEAM),
     &   ' anti cols=', ANTI1, ANTI2

      END SUBROUTINE LEPDF_COMPUTE_RESCALE

C     ==================================================================
      INTEGER FUNCTION LEPDF_COLUMN(IBEAM, IPDG, IHEL)
C     Map (beam slot, ordinary PDG code, helicity=+-1,0) to the 1-based
C     grid column for that beam's loaded grid. Returns 0 if untabulated.
C     Pure lookup into the column map built at LEPDF_LOAD time from the
C     grid file's OWN header (LEPDF_COL_PDG/LEPDF_COL_HEL, populated by
C     LEPDF_BUILD_COLUMN_MAP) -- no column numbers or per-species/scheme
C     assumptions are hardcoded here, so this is correct for the 6FS
C     grid, the 5FS grid (which drops the top-quark columns and shifts
C     everything after them), the electron grids, or any future grid
C     with a different column count/order, without modification.
C     ==================================================================
      IMPLICIT NONE
      INTEGER IBEAM, IPDG, IHEL
      INTEGER IF
      LEPDF_COLUMN = 0
      IF (IBEAM .LT. 1 .OR. IBEAM .GT. NBEAMS) RETURN
      DO IF = 1, LEPDF_NF(IBEAM)
         IF (LEPDF_COL_PDG(IF,IBEAM).EQ.IPDG .AND.
     &        LEPDF_COL_HEL(IF,IBEAM).EQ.IHEL) THEN
            LEPDF_COLUMN = IF
            RETURN
         ENDIF
      ENDDO
      RETURN
      END FUNCTION LEPDF_COLUMN

C     ==================================================================
      SUBROUTINE PARSE_PDG_LINE(LINE, IARR, N, NMAX)
C     Tokenize a whitespace/tab-separated line of integer PDG codes
C     (grid header row 7) into IARR(1:N). Reuses the numeric tokenizer
C     already validated for the x/Q grid rows, then rounds to nearest
C     integer.
C     ==================================================================
      IMPLICIT NONE
      CHARACTER*(*) LINE
      INTEGER N, NMAX
      INTEGER IARR(NMAX)
      DOUBLE PRECISION DARR(NFMAX)
      INTEGER I, NGOT
      CALL PARSE_DBLE_LINE(LINE, DARR, NGOT, NFMAX)
      N = NGOT
      DO I = 1, NGOT
         IARR(I) = NINT(DARR(I))
      ENDDO
      RETURN
      END SUBROUTINE PARSE_PDG_LINE

C     ==================================================================
      SUBROUTINE LEPDF_BUILD_COLUMN_MAP(IBEAM, HELLINE)
C     Parse the raw per-column helicity tag row (grid header row 8;
C     tokens '-','+','0') and combine it with the already-parsed
C     LEPDF_COL_PDG(.,IBEAM) to populate LEPDF_COL_HEL(.,IBEAM), applying
C     the antiparticle charge-conjugation flip: a negative-PDG FERMION
C     column's raw tag is flipped relative to what an ordinary IHEL
C     request means (verified against the public grid: the muL column of
C     the mu- grid matches the muLb column of the mu+ grid at the same
C     (x,Q), as required by charge-conjugation symmetry). Gauge bosons,
C     the Higgs, and the interference states do NOT get this flip -- MG5
C     already includes both charge states of W+/W- as independently
C     tabulated, unflipped columns, so no species in this table needs a
C     flip except charged leptons and quarks.
C     ==================================================================
      IMPLICIT NONE
      INTEGER IBEAM
      CHARACTER*(*) HELLINE
      INTEGER I, L, ISTAT, NTOK, RAWHEL, APDG
      CHARACTER*1 C
      CHARACTER*8 TOK
      LOGICAL INTOK
      NTOK = 0
      INTOK = .FALSE.
      TOK = ' '
      L = 0
      DO I = 1, LEN(HELLINE)
         C = HELLINE(I:I)
         IF (C .EQ. ' ' .OR. C .EQ. CHAR(9)) THEN
            IF (INTOK) THEN
               NTOK = NTOK + 1
               CALL LEPDF_TAG_TO_INT(TOK(1:L), RAWHEL)
               APDG = ABS(LEPDF_COL_PDG(NTOK,IBEAM))
               IF (LEPDF_COL_PDG(NTOK,IBEAM) .LT. 0 .AND.
     &              ((APDG.GE.1 .AND. APDG.LE.6) .OR.
     &               APDG.EQ.11 .OR. APDG.EQ.13 .OR. APDG.EQ.15) .AND.
     &              RAWHEL .NE. 0) THEN
                  LEPDF_COL_HEL(NTOK,IBEAM) = -RAWHEL
               ELSE
                  LEPDF_COL_HEL(NTOK,IBEAM) = RAWHEL
               ENDIF
               INTOK = .FALSE.
               TOK = ' '
               L = 0
            ENDIF
         ELSE
            INTOK = .TRUE.
            L = L + 1
            TOK(L:L) = C
         ENDIF
      ENDDO
      IF (INTOK) THEN
         NTOK = NTOK + 1
         CALL LEPDF_TAG_TO_INT(TOK(1:L), RAWHEL)
         APDG = ABS(LEPDF_COL_PDG(NTOK,IBEAM))
         IF (LEPDF_COL_PDG(NTOK,IBEAM) .LT. 0 .AND.
     &        ((APDG.GE.1 .AND. APDG.LE.6) .OR.
     &         APDG.EQ.11 .OR. APDG.EQ.13 .OR. APDG.EQ.15) .AND.
     &        RAWHEL .NE. 0) THEN
            LEPDF_COL_HEL(NTOK,IBEAM) = -RAWHEL
         ELSE
            LEPDF_COL_HEL(NTOK,IBEAM) = RAWHEL
         ENDIF
      ENDIF
      IF (NTOK .NE. LEPDF_NF(IBEAM)) THEN
         WRITE(*,*) 'LEPDF WARNING: helicity-tag row has ', NTOK,
     &        ' tokens, expected ', LEPDF_NF(IBEAM)
      ENDIF
      RETURN
      END SUBROUTINE LEPDF_BUILD_COLUMN_MAP

C     ==================================================================
      SUBROUTINE LEPDF_TAG_TO_INT(TOK, IHEL)
C     Convert a single raw grid helicity-tag token to +-1/0.
C     ==================================================================
      IMPLICIT NONE
      CHARACTER*(*) TOK
      INTEGER IHEL
      IF (TOK(1:1) .EQ. '-') THEN
         IHEL = -1
      ELSE IF (TOK(1:1) .EQ. '+') THEN
         IHEL = +1
      ELSE IF (TOK(1:1) .EQ. '0') THEN
         IHEL = 0
      ELSE
         WRITE(*,*) 'LEPDF WARNING: unrecognized helicity tag "',
     &        TOK, '"; treating as 0'
         IHEL = 0
      ENDIF
      RETURN
      END SUBROUTINE LEPDF_TAG_TO_INT

C     ==================================================================
      LOGICAL FUNCTION LEPDF_IS_UNSUPPORTED_INTERFERENCE(IPDG)
C     Flags PDG codes that correspond to GENUINE, physically nonzero
C     interference fluxes in the LePDF grid (Z/gamma mixing, PDG 2223;
C     h/Z_L mixing, PDG 2523) which this patch does NOT implement (they
C     require interference matrix elements, not just a flux fold - see
C     project notes). Used to turn a silent "0 flux" (which would look
C     identical to a genuinely-absent state, e.g. a right-handed
C     neutrino, and would silently produce a zero cross section with no
C     indication why) into a clear, loud error instead.
C     ==================================================================
      IMPLICIT NONE
      INTEGER IPDG
      LEPDF_IS_UNSUPPORTED_INTERFERENCE = (IPDG.EQ.2223 .OR.
     &     IPDG.EQ.2523 .OR. IPDG.EQ.-2223 .OR. IPDG.EQ.-2523)
      RETURN
      END FUNCTION LEPDF_IS_UNSUPPORTED_INTERFERENCE

C     ==================================================================
      DOUBLE PRECISION FUNCTION LEPDF_XF(IBEAM, IPDG, IHEL, X, Q)
C     Return x*f(x,Q) for the (beam, ordinary PDG code, helicity) parton,
C     by bilinear interpolation in (log10 x, log10 Q).
C     ==================================================================
      IMPLICIT NONE
      INTEGER IBEAM, IPDG, IHEL
      DOUBLE PRECISION X, Q
      INTEGER ICOL, IX, IQ
      DOUBLE PRECISION LX, LQ, TX, TQ, F00, F10, F01, F11, RVAL
      DOUBLE PRECISION WINDOW, CVAL, BUMP

      IF (.NOT. LEPDF_LOADED(IBEAM)) THEN
         WRITE(*,*) 'LEPDF_XF ERROR: beam', IBEAM,
     &        ' grid not loaded (call LEPDF_LOAD first).'
         STOP 1
      ENDIF

      IF (LEPDF_IS_UNSUPPORTED_INTERFERENCE(IPDG)) THEN
         WRITE(*,*) 'LEPDF_XF ERROR: PDG', IPDG, ' is a Z/gamma or'
         WRITE(*,*) '  h/Z_L INTERFERENCE state. This flux is genuinely'
         WRITE(*,*) '  nonzero in the LePDF grid but is NOT supported by'
         WRITE(*,*) '  this patch (it requires interference matrix'
         WRITE(*,*) '  elements, not just a flux fold). Returning 0 here'
         WRITE(*,*) '  would silently give a WRONG (not just incomplete)'
         WRITE(*,*) '  cross section, so we stop instead. See README.'
         STOP 1
      ENDIF

      ICOL = LEPDF_COLUMN(IBEAM, IPDG, IHEL)
      IF (ICOL .EQ. 0) THEN
         LEPDF_XF = 0.0D0
         RETURN
      ENDIF

      IF (X .LT. LEPDF_XMIN(IBEAM) .OR. X .GT. LEPDF_XMAX(IBEAM)) THEN
         WRITE(*,*) 'LEPDF_XF ERROR: x out of range: ', X,
     &        ' beam', IBEAM
         STOP 1
      ENDIF
      IF (Q .LT. LEPDF_QMIN(IBEAM) .OR. Q .GT. LEPDF_QMAX(IBEAM)) THEN
         WRITE(*,*) 'LEPDF_XF ERROR: Q out of grid range: ', Q,
     &        ' beam', IBEAM, ' QMIN=', LEPDF_QMIN(IBEAM)
         STOP 1
      ENDIF

      LX = LOG10(X)
      LQ = LOG10(Q)
      CALL LOCATE(LEPDF_LX(1,IBEAM), LEPDF_NX(IBEAM), LX, IX)
      CALL LOCATE(LEPDF_LQ(1,IBEAM), LEPDF_NQ(IBEAM), LQ, IQ)
      IF (IX .LT. 1) IX = 1
      IF (IX .GE. LEPDF_NX(IBEAM)) IX = LEPDF_NX(IBEAM) - 1
      IF (IQ .LT. 1) IQ = 1
      IF (IQ .GE. LEPDF_NQ(IBEAM)) IQ = LEPDF_NQ(IBEAM) - 1

      TX = (LX-LEPDF_LX(IX,IBEAM)) /
     &     (LEPDF_LX(IX+1,IBEAM)-LEPDF_LX(IX,IBEAM))
      TQ = (LQ-LEPDF_LQ(IQ,IBEAM)) /
     &     (LEPDF_LQ(IQ+1,IBEAM)-LEPDF_LQ(IQ,IBEAM))

      F00 = LEPDF_XFG(IX  , IQ  , ICOL, IBEAM)
      F10 = LEPDF_XFG(IX+1, IQ  , ICOL, IBEAM)
      F01 = LEPDF_XFG(IX  , IQ+1, ICOL, IBEAM)
      F11 = LEPDF_XFG(IX+1, IQ+1, ICOL, IBEAM)

      LEPDF_XF = (1.D0-TX)*(1.D0-TQ)*F00 + TX*(1.D0-TQ)*F10
     &         + (1.D0-TX)*TQ*F01       + TX*TQ*F11

      IF (LEPDF_RESCALE_READY(IBEAM) .AND.
     &    (ICOL .EQ. LEPDF_VALCOL1(IBEAM) .OR.
     &     ICOL .EQ. LEPDF_VALCOL2(IBEAM))) THEN
C        Hard cutoff at LEPDF_XSAFE: trust the raw grid's continuum
C        interpolation below it, and replace it entirely with a wide,
C        MadEvent-resolvable top-hat bump above it. No transition
C        band is needed here because
C        LEPDF_XSAFE was chosen conservatively enough that the raw grid
C        is not yet distorted by the delta-function tabulation artifact.
         IF (ICOL .EQ. LEPDF_VALCOL1(IBEAM)) THEN
            CVAL = (1.D0-TQ)*LEPDF_CCOEF1(IQ,IBEAM)
     &           + TQ*LEPDF_CCOEF1(IQ+1,IBEAM)
         ELSE
            CVAL = (1.D0-TQ)*LEPDF_CCOEF2(IQ,IBEAM)
     &           + TQ*LEPDF_CCOEF2(IQ+1,IBEAM)
         ENDIF
         IF (X .GE. LEPDF_XSAFE) THEN
            BUMP = 1.0D0/(1.0D0-LEPDF_XSAFE)
            LEPDF_XF = X*CVAL*BUMP
         ENDIF
      ENDIF

      RETURN
      END FUNCTION LEPDF_XF

C     ==================================================================
      SUBROUTINE LOCATE(XX, N, X, J)
      IMPLICIT NONE
      INTEGER N, J, JL, JU, JM
      DOUBLE PRECISION XX(N), X
      JL = 0
      JU = N + 1
 10   IF (JU - JL .GT. 1) THEN
         JM = (JU + JL) / 2
         IF (X .GE. XX(JM)) THEN
            JL = JM
         ELSE
            JU = JM
         ENDIF
         GOTO 10
      ENDIF
      J = JL
      RETURN
      END SUBROUTINE LOCATE

      SUBROUTINE PARSE_DBLE_LINE(LINE, ARR, N, NMAX)
      IMPLICIT NONE
      CHARACTER*(*) LINE
      INTEGER N, NMAX
      DOUBLE PRECISION ARR(NMAX)
      INTEGER I, L, ISTAT
      CHARACTER*1 C
      CHARACTER*64 TOK
      LOGICAL INTOK
      N = 0
      INTOK = .FALSE.
      TOK = ' '
      L = 0
      DO I = 1, LEN(LINE)
         C = LINE(I:I)
         IF (C .EQ. ' ' .OR. C .EQ. CHAR(9)) THEN
            IF (INTOK) THEN
               N = N + 1
               READ(TOK(1:L),*,IOSTAT=ISTAT) ARR(N)
               INTOK = .FALSE.
               TOK = ' '
               L = 0
            ENDIF
         ELSE
            INTOK = .TRUE.
            L = L + 1
            TOK(L:L) = C
         ENDIF
      ENDDO
      IF (INTOK) THEN
         N = N + 1
         READ(TOK(1:L),*,IOSTAT=ISTAT) ARR(N)
      ENDIF
      RETURN
      END SUBROUTINE PARSE_DBLE_LINE

      SUBROUTINE PARSE_ROW(LINE, ARR, N, NMAX)
      IMPLICIT NONE
      CHARACTER*(*) LINE
      INTEGER N, NMAX
      DOUBLE PRECISION ARR(NMAX)
      INTEGER NGOT
      CALL PARSE_DBLE_LINE(LINE, ARR, NGOT, NMAX)
      IF (NGOT .NE. N) THEN
         WRITE(*,*) 'PARSE_ROW WARNING: expected', N, ' got', NGOT
      ENDIF
      RETURN
      END SUBROUTINE PARSE_ROW

      SUBROUTINE COUNT_TOKENS(LINE, N)
      IMPLICIT NONE
      CHARACTER*(*) LINE
      INTEGER N, I
      CHARACTER*1 C
      LOGICAL INTOK
      N = 0
      INTOK = .FALSE.
      DO I = 1, LEN(LINE)
         C = LINE(I:I)
         IF (C .EQ. ' ' .OR. C .EQ. CHAR(9)) THEN
            INTOK = .FALSE.
         ELSE
            IF (.NOT. INTOK) N = N + 1
            INTOK = .TRUE.
         ENDIF
      ENDDO
      RETURN
      END SUBROUTINE COUNT_TOKENS

C     ==================================================================
      SUBROUTINE LEPDF_RESOLVE_AND_LOAD(IBEAM, FILE_EXPLICIT,
     &     ID_CATALOG, LPP_SIGN)
C     Resolve which grid file to use for beam IBEAM, with priority:
C       1) FILE_EXPLICIT, if non-blank
C       2) catalog lookup of ID_CATALOG in lepdf_pdfsets.index
C       3) auto-infer from sign(LPP_SIGN): positive -> mu- grid,
C          negative -> mu+ grid (fixed naming convention)
C     then calls LEPDF_LOAD(IBEAM, resolved_filename).
C     ==================================================================
      IMPLICIT NONE
      INTEGER IBEAM, ID_CATALOG, LPP_SIGN
      CHARACTER*(*) FILE_EXPLICIT
      CHARACTER*300 RESOLVED
      LOGICAL FOUND

      IF (LEN_TRIM(FILE_EXPLICIT) .GT. 0) THEN
         RESOLVED = FILE_EXPLICIT
      ELSE IF (ID_CATALOG .GT. 0) THEN
         CALL LEPDF_CATALOG_LOOKUP(ID_CATALOG, RESOLVED, FOUND)
         IF (.NOT. FOUND) THEN
            WRITE(*,*) 'LEPDF ERROR: catalog id ', ID_CATALOG,
     &           ' not found in lepdf_pdfsets.index'
            STOP 1
         ENDIF
      ELSE
         IF (LPP_SIGN .GT. 0) THEN
            RESOLVED = 'LePDF_mu_6FS_0000.dat'
         ELSE
            RESOLVED = 'LePDF_mub_6FS_0000.dat'
         ENDIF
         WRITE(*,*) 'LEPDF: auto-inferred grid for beam', IBEAM,
     &        ' from sign(lpp)=', LPP_SIGN, ' -> ', TRIM(RESOLVED)
      ENDIF

      CALL LEPDF_LOAD(IBEAM, TRIM(RESOLVED))
      RETURN
      END SUBROUTINE LEPDF_RESOLVE_AND_LOAD

C     ==================================================================
      SUBROUTINE LEPDF_READ_INFO(IBEAM, DATFNAME)
C     Parse the .info file companion to the grid loaded for beam IBEAM,
C     deriving its name from DATFNAME by replacing the "_0000.dat"
C     suffix with ".info" (e.g. "LePDF_mu_6FS_0000.dat" ->
C     "LePDF_mu_6FS.info"). Extracts the SM parameters actually used to
C     compute the grid: MMuon, MTau, MW, MZ, MHiggs, MCharm, MBottom,
C     MTop (absent for a 5-flavour-scheme grid; left at the -1.0D0
C     sentinel in that case), and AlphaS_MZ. Non-fatal if the .info
C     file cannot be found: LEPDF_INFO_LOADED(IBEAM) is simply left
C     .FALSE., and LEPDF_CHECK_SM_PARAMS silently skips the comparison
C     for that beam.
C     ==================================================================
      IMPLICIT NONE
      INTEGER IBEAM
      CHARACTER*(*) DATFNAME
      CHARACTER*300 INFONAME, LINE, KEY, VAL
      INTEGER IU, IOS, LSUF, LBASE, ICOLON, I, LL

      LEPDF_INFO_LOADED(IBEAM) = .FALSE.
      LEPDF_INFO_MMUON(IBEAM)     = -1.0D0
      LEPDF_INFO_MTAU(IBEAM)      = -1.0D0
      LEPDF_INFO_MW(IBEAM)        = -1.0D0
      LEPDF_INFO_MZ(IBEAM)        = -1.0D0
      LEPDF_INFO_MHIGGS(IBEAM)    = -1.0D0
      LEPDF_INFO_MCHARM(IBEAM)    = -1.0D0
      LEPDF_INFO_MBOTTOM(IBEAM)   = -1.0D0
      LEPDF_INFO_MTOP(IBEAM)      = -1.0D0
      LEPDF_INFO_ALPHAS_MZ(IBEAM) = -1.0D0

C     Derive INFONAME from DATFNAME: strip a trailing "_0000.dat"
C     (9 characters) and append ".info". If DATFNAME does not end in
C     that exact suffix (unexpected, e.g. a hand-renamed file), give up
C     quietly -- the fold itself does not require the .info file.
      LBASE = LEN_TRIM(DATFNAME)
      LSUF = 9
      IF (LBASE .LE. LSUF) RETURN
      IF (DATFNAME(LBASE-LSUF+1:LBASE) .NE. '_0000.dat') RETURN
      INFONAME = DATFNAME(1:LBASE-LSUF) // '.info'

      IU = 60 + IBEAM
      OPEN(UNIT=IU, FILE=TRIM(INFONAME), STATUS='OLD', IOSTAT=IOS)
      IF (IOS .NE. 0) THEN
         OPEN(UNIT=IU, FILE='../'//TRIM(INFONAME), STATUS='OLD',
     &        IOSTAT=IOS)
      ENDIF
      IF (IOS .NE. 0) THEN
         WRITE(*,*) 'LEPDF_READ_INFO: no companion .info file found ',
     &        '(', TRIM(INFONAME), ') -- SM-parameter cross-check ',
     &        'skipped for beam', IBEAM
         RETURN
      ENDIF

 10   READ(IU,'(A)',IOSTAT=IOS) LINE
      IF (IOS .NE. 0) GOTO 20
C     Strip a trailing carriage return (.info files are CRLF-terminated)
      LL = LEN_TRIM(LINE)
      IF (LL .GT. 0) THEN
         IF (ICHAR(LINE(LL:LL)) .EQ. 13) LL = LL - 1
      ENDIF
      IF (LL .EQ. 0) GOTO 10
      ICOLON = INDEX(LINE(1:LL), ':')
      IF (ICOLON .EQ. 0) GOTO 10
      KEY = LINE(1:ICOLON-1)
      VAL = LINE(ICOLON+1:LL)
C     Only the first token after ":" matters for the scalar parameters
C     we read here (array-valued keys like AlphaS_Qs/AlphaS_Vals are
C     not needed and are safely ignored by the generic string match
C     below, since none of our target keys are prefixes of theirs
C     except AlphaS_MZ itself, which is matched by exact key equality).
      IF (TRIM(ADJUSTL(KEY)) .EQ. 'MMuon') THEN
         READ(VAL,*,IOSTAT=IOS) LEPDF_INFO_MMUON(IBEAM)
      ELSE IF (TRIM(ADJUSTL(KEY)) .EQ. 'MTau') THEN
         READ(VAL,*,IOSTAT=IOS) LEPDF_INFO_MTAU(IBEAM)
      ELSE IF (TRIM(ADJUSTL(KEY)) .EQ. 'MW') THEN
         READ(VAL,*,IOSTAT=IOS) LEPDF_INFO_MW(IBEAM)
      ELSE IF (TRIM(ADJUSTL(KEY)) .EQ. 'MZ') THEN
         READ(VAL,*,IOSTAT=IOS) LEPDF_INFO_MZ(IBEAM)
      ELSE IF (TRIM(ADJUSTL(KEY)) .EQ. 'MHiggs') THEN
         READ(VAL,*,IOSTAT=IOS) LEPDF_INFO_MHIGGS(IBEAM)
      ELSE IF (TRIM(ADJUSTL(KEY)) .EQ. 'MCharm') THEN
         READ(VAL,*,IOSTAT=IOS) LEPDF_INFO_MCHARM(IBEAM)
      ELSE IF (TRIM(ADJUSTL(KEY)) .EQ. 'MBottom') THEN
         READ(VAL,*,IOSTAT=IOS) LEPDF_INFO_MBOTTOM(IBEAM)
      ELSE IF (TRIM(ADJUSTL(KEY)) .EQ. 'MTop') THEN
         READ(VAL,*,IOSTAT=IOS) LEPDF_INFO_MTOP(IBEAM)
      ELSE IF (TRIM(ADJUSTL(KEY)) .EQ. 'AlphaS_MZ') THEN
         READ(VAL,*,IOSTAT=IOS) LEPDF_INFO_ALPHAS_MZ(IBEAM)
      ENDIF
      GOTO 10

 20   CLOSE(IU)
      LEPDF_INFO_LOADED(IBEAM) = .TRUE.
      WRITE(*,*) 'LEPDF_READ_INFO: read SM parameters from ',
     &     TRIM(INFONAME), ' for beam', IBEAM
      WRITE(*,*) '  MZ=',LEPDF_INFO_MZ(IBEAM),
     &     ' MW=',LEPDF_INFO_MW(IBEAM),
     &     ' MHiggs=',LEPDF_INFO_MHIGGS(IBEAM)
      WRITE(*,*) '  MTop=',LEPDF_INFO_MTOP(IBEAM),
     &     ' MBottom=',LEPDF_INFO_MBOTTOM(IBEAM),
     &     ' MCharm=',LEPDF_INFO_MCHARM(IBEAM)
      WRITE(*,*) '  AlphaS_MZ=',LEPDF_INFO_ALPHAS_MZ(IBEAM)
      RETURN
      END SUBROUTINE LEPDF_READ_INFO

C     ==================================================================
      SUBROUTINE LEPDF_CHECK_SM_PARAMS(PC_ASMZ, TOL, NEW_ASMZ)
C     Compare the SM parameters in Cards/param_card.dat (read directly,
C     by PDG code, from its standard SLHA-format "Block mass" section --
C     deliberately NOT via the model's own coupl.inc common block,
C     since that block's variable names are auto-generated per UFO
C     model and are not stable across models, e.g. "MZ" in some models,
C     "MDL_MZ" in others) against the values read from whichever LePDF
C     .info file(s) are active, for every LEPDF_ACTIVE beam.
C
C     Only MZ, MHiggs, and MTop are compared with an explicit WARNING
C     on mismatch: these enter the hard-process matrix element directly
C     as on-shell masses, so a mismatch there is a genuine physics
C     inconsistency worth flagging. MBottom and MCharm are printed for
C     information only (no warning): in LePDF's own calculation these
C     are DGLAP evolution thresholds, and it is normal, expected
C     practice -- exactly as for ordinary proton PDFs -- for the hard
C     process to nonetheless treat these flavors as exactly massless;
C     a "mismatch" here does not indicate an error. MW is not compared
C     at all, since it is typically a derived (not an independent
C     SLHA-block) quantity in the on-shell electroweak scheme and is
C     therefore not reliably present in param_card.dat's own text.
C
C     AlphaS_MZ is, as before, always adopted from the LePDF grid
C     (returned in NEW_ASMZ) whenever available, mirroring exactly how
C     an ordinary external PDF's alpha_s(MZ) would already be adopted
C     via MadGraph's own pre-existing pdfwrap mechanism.
C     ==================================================================
      IMPLICIT NONE
      DOUBLE PRECISION PC_ASMZ, TOL, NEW_ASMZ
      INTEGER IBEAM
      DOUBLE PRECISION PC_MZ, PC_MHIGGS, PC_MTOP, PC_MBOTTOM, PC_MCHARM
      LOGICAL FOUND_MZ, FOUND_MH, FOUND_MT, FOUND_MB, FOUND_MC

      NEW_ASMZ = PC_ASMZ

      CALL LEPDF_READ_PARAM_CARD_MASS(23, PC_MZ, FOUND_MZ)
      CALL LEPDF_READ_PARAM_CARD_MASS(25, PC_MHIGGS, FOUND_MH)
      CALL LEPDF_READ_PARAM_CARD_MASS(6, PC_MTOP, FOUND_MT)
      CALL LEPDF_READ_PARAM_CARD_MASS(5, PC_MBOTTOM, FOUND_MB)
      CALL LEPDF_READ_PARAM_CARD_MASS(4, PC_MCHARM, FOUND_MC)

      DO IBEAM = 1, NBEAMS
         IF (.NOT. LEPDF_LOADED(IBEAM)) CYCLE
         IF (.NOT. LEPDF_INFO_LOADED(IBEAM)) CYCLE

         IF (FOUND_MZ) CALL LEPDF_WARN_IF_DIFFERENT('MZ', IBEAM,
     &        PC_MZ, LEPDF_INFO_MZ(IBEAM), TOL)
         IF (FOUND_MH) CALL LEPDF_WARN_IF_DIFFERENT('MHiggs', IBEAM,
     &        PC_MHIGGS, LEPDF_INFO_MHIGGS(IBEAM), TOL)
         IF (FOUND_MT .AND. LEPDF_INFO_MTOP(IBEAM).GT.0.0D0) THEN
            CALL LEPDF_WARN_IF_DIFFERENT('MTop', IBEAM,
     &           PC_MTOP, LEPDF_INFO_MTOP(IBEAM), TOL)
         ENDIF

C        Informational only (no warning): see the header comment above
C        for why a mismatch here is normal/expected, not an error.
         IF (FOUND_MB) THEN
            WRITE(*,*) 'LEPDF: param_card MBottom=',PC_MBOTTOM,
     &           ' vs LePDF evolution-threshold MBottom=',
     &           LEPDF_INFO_MBOTTOM(IBEAM),' (beam',IBEAM,
     &           ') -- informational only, see documentation.'
         ENDIF
         IF (FOUND_MC) THEN
            WRITE(*,*) 'LEPDF: param_card MCharm=',PC_MCHARM,
     &           ' vs LePDF evolution-threshold MCharm=',
     &           LEPDF_INFO_MCHARM(IBEAM),' (beam',IBEAM,
     &           ') -- informational only, see documentation.'
         ENDIF

         IF (LEPDF_INFO_ALPHAS_MZ(IBEAM) .GT. 0.0D0) THEN
            IF (NEW_ASMZ .NE. PC_ASMZ .AND.
     &           ABS(NEW_ASMZ-LEPDF_INFO_ALPHAS_MZ(IBEAM))
     &           .GT. TOL*NEW_ASMZ) THEN
               WRITE(*,*) 'LEPDF WARNING: LePDF-active beams ',
     &              'disagree on AlphaS_MZ; using beam 1''s value.'
            ELSE
               NEW_ASMZ = LEPDF_INFO_ALPHAS_MZ(IBEAM)
            ENDIF
         ENDIF
      ENDDO

      IF (NEW_ASMZ .NE. PC_ASMZ) THEN
         WRITE(*,*) 'LEPDF: adopting AlphaS_MZ=',NEW_ASMZ,
     &        ' from the LePDF grid (param_card value was ',
     &        PC_ASMZ,'), consistent with how an ordinary external ',
     &        'PDF set''s alpha_s(MZ) would normally be adopted.'
      ENDIF

      RETURN
      END SUBROUTINE LEPDF_CHECK_SM_PARAMS

C     ==================================================================
      SUBROUTINE LEPDF_READ_PARAM_CARD_MASS(PDGID, VALUE, FOUND)
C     Read Cards/param_card.dat directly (its standard, model-
C     independent SLHA-like text format) and return the mass value
C     associated with PDG code PDGID from its "Block mass" section.
C     This deliberately avoids depending on the host UFO model's own
C     compiled common-block variable names (e.g. "MZ" vs "MDL_MZ"),
C     which vary between models and were found, by direct compilation,
C     not to be reliably predictable in advance.
C     ==================================================================
      IMPLICIT NONE
      INTEGER PDGID
      DOUBLE PRECISION VALUE
      LOGICAL FOUND
      INTEGER IU, IOS, THISPDG, LL, I
      CHARACTER*300 LINE, LINE_UC
      LOGICAL IN_MASS_BLOCK

      FOUND = .FALSE.
      VALUE = -1.0D0
      IN_MASS_BLOCK = .FALSE.

      IU = 66
      OPEN(UNIT=IU, FILE='Cards/param_card.dat', STATUS='OLD',
     &     IOSTAT=IOS)
      IF (IOS .NE. 0) THEN
         OPEN(UNIT=IU, FILE='../Cards/param_card.dat', STATUS='OLD',
     &        IOSTAT=IOS)
      ENDIF
      IF (IOS .NE. 0) THEN
         OPEN(UNIT=IU, FILE='../../Cards/param_card.dat',
     &        STATUS='OLD', IOSTAT=IOS)
      ENDIF
      IF (IOS .NE. 0) THEN
C        Event generation actually executes from a G*/ subdirectory,
C        three levels below the top-level process directory that
C        contains Cards/ (SubProcesses/P*/G*/ -> up three).
         OPEN(UNIT=IU, FILE='../../../Cards/param_card.dat',
     &        STATUS='OLD', IOSTAT=IOS)
      ENDIF
      IF (IOS .NE. 0) RETURN

 10   READ(IU,'(A)',IOSTAT=IOS) LINE
      IF (IOS .NE. 0) GOTO 20
      LL = LEN_TRIM(LINE)
      IF (LL .EQ. 0) GOTO 10
      LINE_UC = LINE
      DO I = 1, LL
         IF (LINE_UC(I:I).GE.'a' .AND. LINE_UC(I:I).LE.'z') THEN
            LINE_UC(I:I) = CHAR(ICHAR(LINE_UC(I:I))-32)
         ENDIF
      ENDDO

      IF (.NOT. IN_MASS_BLOCK) THEN
         IF (INDEX(LINE_UC,'BLOCK') .EQ. 1 .AND.
     &        INDEX(LINE_UC,'MASS') .GT. 0) THEN
            IN_MASS_BLOCK = .TRUE.
         ENDIF
         GOTO 10
      ELSE
         IF (INDEX(LINE_UC,'BLOCK') .EQ. 1 .OR.
     &        INDEX(LINE_UC,'DECAY') .EQ. 1) THEN
C           A new block/decay section has begun: stop scanning.
            GOTO 20
         ENDIF
         IF (LINE_UC(1:1) .EQ. '#') GOTO 10
         READ(LINE,*,IOSTAT=IOS) THISPDG
         IF (IOS .NE. 0) GOTO 10
         IF (THISPDG .EQ. PDGID) THEN
            READ(LINE,*,IOSTAT=IOS) THISPDG, VALUE
            IF (IOS .EQ. 0) FOUND = .TRUE.
            GOTO 20
         ENDIF
         GOTO 10
      ENDIF

 20   CLOSE(IU)
      RETURN
      END SUBROUTINE LEPDF_READ_PARAM_CARD_MASS

C     ==================================================================
      SUBROUTINE LEPDF_WARN_IF_DIFFERENT(NAME, IBEAM, PCVAL, INFOVAL,
     &     TOL)
C     Print a clear warning if PCVAL (from param_card.dat, as currently
C     loaded) and INFOVAL (from the LePDF .info file) differ by more
C     than the fractional tolerance TOL. Does NOT modify either value:
C     masses are only ever compared, never silently overridden, since
C     SETPARA has already derived many dependent quantities from the
C     param_card value by the time this check runs.
C     ==================================================================
      IMPLICIT NONE
      CHARACTER*(*) NAME
      INTEGER IBEAM
      DOUBLE PRECISION PCVAL, INFOVAL, TOL

      IF (INFOVAL .LE. 0.0D0) RETURN
      IF (ABS(PCVAL-INFOVAL) .GT. TOL*MAX(ABS(INFOVAL),1.0D-10)) THEN
         WRITE(*,*) 'LEPDF WARNING: param_card.dat ',TRIM(NAME),
     &        ' = ',PCVAL,' differs from the LePDF grid''s own ',
     &        'value (',INFOVAL,') for beam',IBEAM,'. The grid was ',
     &        'computed assuming this value; for full consistency, ',
     &        'consider updating param_card.dat to match.'
      ENDIF
      RETURN
      END SUBROUTINE LEPDF_WARN_IF_DIFFERENT

C     ==================================================================
      SUBROUTINE LEPDF_CATALOG_LOOKUP(ID_CATALOG, FNAME, FOUND)
C     Look up ID_CATALOG in lepdf_pdfsets.index (format: "<id> <filename>"
C     per line, '#' comments allowed) and return the matching filename.
C     ==================================================================
      IMPLICIT NONE
      INTEGER ID_CATALOG
      CHARACTER*(*) FNAME
      LOGICAL FOUND
      INTEGER IU, IOS, IDVAL
      CHARACTER*300 LINE, FTMP
      IU = 52
      FOUND = .FALSE.
      OPEN(UNIT=IU, FILE='lepdf_pdfsets.index', STATUS='OLD',
     &     IOSTAT=IOS)
      IF (IOS .NE. 0) THEN
         OPEN(UNIT=IU, FILE='../lepdf_pdfsets.index', STATUS='OLD',
     &        IOSTAT=IOS)
      ENDIF
      IF (IOS .NE. 0) THEN
         WRITE(*,*) 'LEPDF ERROR: cannot open lepdf_pdfsets.index'
         STOP 1
      ENDIF
 10   READ(IU,'(A)',IOSTAT=IOS) LINE
      IF (IOS .NE. 0) GOTO 20
      IF (LEN_TRIM(LINE) .EQ. 0) GOTO 10
      IF (LINE(1:1) .EQ. '#') GOTO 10
      READ(LINE,*,IOSTAT=IOS) IDVAL, FTMP
      IF (IOS .NE. 0) GOTO 10
      IF (IDVAL .EQ. ID_CATALOG) THEN
         FNAME = FTMP
         FOUND = .TRUE.
         GOTO 20
      ENDIF
      GOTO 10
 20   CLOSE(IU)
      RETURN
      END SUBROUTINE LEPDF_CATALOG_LOOKUP

      END MODULE LEPDF_MOD
