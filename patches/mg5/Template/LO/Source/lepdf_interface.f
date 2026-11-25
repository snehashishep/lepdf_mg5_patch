C     LEPDF_MOD: two-beam reader for helicity-resolved LePDF grids.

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

C     (PDG, helicity) -> column map, built from grid header rows 7-8.
      INTEGER :: LEPDF_COL_PDG(NFMAX,NBEAMS)
      INTEGER :: LEPDF_COL_HEL(NFMAX,NBEAMS)

C     SM parameters from the grid's .info file (-1 if absent).
      LOGICAL :: LEPDF_INFO_LOADED(NBEAMS) = .FALSE.
      DOUBLE PRECISION :: LEPDF_INFO_MMUON(NBEAMS), LEPDF_INFO_MTAU(NBEAMS)
      DOUBLE PRECISION :: LEPDF_INFO_MW(NBEAMS), LEPDF_INFO_MZ(NBEAMS)
      DOUBLE PRECISION :: LEPDF_INFO_MHIGGS(NBEAMS)
      DOUBLE PRECISION :: LEPDF_INFO_MCHARM(NBEAMS), LEPDF_INFO_MBOTTOM(NBEAMS)
      DOUBLE PRECISION :: LEPDF_INFO_MTOP(NBEAMS)
      DOUBLE PRECISION :: LEPDF_INFO_ALPHAS_MZ(NBEAMS)

C     Near-x=1 valence calibration (see LEPDF_COMPUTE_RESCALE).
      INTEGER :: LEPDF_VALCOL1(NBEAMS), LEPDF_VALCOL2(NBEAMS)
      DOUBLE PRECISION :: LEPDF_RESCALE(NQMAX,NBEAMS)
      LOGICAL :: LEPDF_RESCALE_READY(NBEAMS)
      DOUBLE PRECISION :: LEPDF_CCOEF1(NQMAX,NBEAMS)
      DOUBLE PRECISION :: LEPDF_CCOEF2(NQMAX,NBEAMS)
      DOUBLE PRECISION, PARAMETER :: LEPDF_EPS_WINDOW = 1.0D-2
      DOUBLE PRECISION, PARAMETER :: LEPDF_EPS_BUMP   = 1.0D-2
C     Valence cutoff x_safe; run_card value set via LEPDF_SET_XSAFE.
      DOUBLE PRECISION, SAVE :: LEPDF_XSAFE = 0.99D0

      CONTAINS

C     ==================================================================
      SUBROUTINE LEPDF_SET_XSAFE(VAL)
C     Set x_safe; must precede LEPDF_LOAD, whose calibration reads it.
      IMPLICIT NONE
      DOUBLE PRECISION VAL
      LEPDF_XSAFE = VAL
      END SUBROUTINE LEPDF_SET_XSAFE

C     ==================================================================
      SUBROUTINE LEPDF_LOAD(IBEAM, FNAME)
C     Read a LePDF *_0000.dat grid file into memory, into slot IBEAM.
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
C        madevent runs in G*/, one level below the grid symlink.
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
C     Rows 7-8: per-column PDG codes and helicity tags.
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

C     Companion .info file (optional).
      CALL LEPDF_READ_INFO(IBEAM, FNAME)

      LEPDF_RESCALE_READY(IBEAM) = .FALSE.
      CALL LEPDF_COMPUTE_RESCALE(IBEAM)
      LEPDF_RESCALE_READY(IBEAM) = .TRUE.

      END SUBROUTINE LEPDF_LOAD

C     ==================================================================
      DOUBLE PRECISION FUNCTION LEPDF_XF_RAW(IBEAM, ICOL, X, Q)
C     Bilinear log-log interpolation of column ICOL, without x_safe.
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
C     Endpoint weights c1 (L), c2 (R) above x_safe, per Q node, from
C     chirality conservation: net R number = 1/2, net L-doublet number
C     (L + its neutrino) = 1/2. The bulk integrals stop at x_safe.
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

      NX = LEPDF_NX(IBEAM)
      NQ = LEPDF_NQ(IBEAM)

C     Grid columns: eL=1 eR=2 muL=4 muR=5; antiparticle = particle+9.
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

      IF (LEPDF_VALCOL1(IBEAM) .LE. 9) THEN
         ANTI1 = LEPDF_VALCOL1(IBEAM) + 9
         ANTI2 = LEPDF_VALCOL2(IBEAM) + 9
      ELSE
         ANTI1 = LEPDF_VALCOL1(IBEAM) - 9
         ANTI2 = LEPDF_VALCOL2(IBEAM) - 9
      ENDIF

      DO IQ = 1, NQ
         QVAL = LEPDF_Q(IQ,IBEAM)

C        Antiparticle number integrals (trapezoid on grid nodes).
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

C        Valence number integrals up to x_safe (fine interpolation).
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
C        Segment 2: log-spaced in 1-x, 0.9 to LEPDF_XSAFE. Near x=1 the
C        grid nodes are ~1e-6 apart and the density rises steeply; a
C        uniform step (~3e-5) overestimates N_h there and zeroes the
C        endpoint weights for 1-x_safe below ~1e-5.
         XA = 0.9D0
         XB = LEPDF_XSAFE
         NFINE = 3000
         FINESUM1 = 0.0D0
         FINESUM2 = 0.0D0
         DO I = 0, NFINE
            XX = 1.0D0-(1.0D0-XA)*((1.0D0-XB)/(1.0D0-XA))
     &           **(DBLE(I)/DBLE(NFINE))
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

C        Endpoint weights from chirality conservation. Gauge interactions
C        conserve right-chiral lepton number and left-chiral doublet number
C        (L + its neutrino) separately, so for an unpolarized beam each is
C        1/2 at every Q. Above x_safe goes what the bulk (x < x_safe) leaves:
C          c_R = 1/2 - N_R,   c_L = 1/2 - N_L - N_nu   (net numbers).
C        The neutrino column is two after the L column on every grid
C        (eL=1/nue=3, muL=4/numu=6, muLb=13/numub=15); XF_SUM is its net
C        number integral.
         XF_SUM = 0.0D0
         DO IX = 1, NX-1
            XF_SUM = XF_SUM + 0.5D0*(
     &       (LEPDF_XFG(IX,IQ,LEPDF_VALCOL1(IBEAM)+2,IBEAM)
     &       -LEPDF_XFG(IX,IQ,ANTI1+2,IBEAM))/LEPDF_X(IX,IBEAM)
     &      +(LEPDF_XFG(IX+1,IQ,LEPDF_VALCOL1(IBEAM)+2,IBEAM)
     &       -LEPDF_XFG(IX+1,IQ,ANTI1+2,IBEAM))/LEPDF_X(IX+1,IBEAM))
     &      *(LEPDF_X(IX+1,IBEAM)-LEPDF_X(IX,IBEAM))
         ENDDO
         LEPDF_CCOEF1(IQ,IBEAM) = MAX(0.0D0,
     &        0.5D0-(NUM_VAL1+XF_SUM-N_ANTI1))
         LEPDF_CCOEF2(IQ,IBEAM) = MAX(0.0D0,
     &        0.5D0-(NUM_VAL2-N_ANTI2))
C        Legacy array, unused by LEPDF_XF.
         LEPDF_RESCALE(IQ,IBEAM) = 1.0D0
      ENDDO

      WRITE(*,*) 'LEPDF_COMPUTE_RESCALE: beam', IBEAM,
     &   ' valence cols=', LEPDF_VALCOL1(IBEAM), LEPDF_VALCOL2(IBEAM),
     &   ' anti cols=', ANTI1, ANTI2

      END SUBROUTINE LEPDF_COMPUTE_RESCALE

C     ==================================================================
      INTEGER FUNCTION LEPDF_COLUMN(IBEAM, IPDG, IHEL)
C     Grid column for (PDG, helicity) on beam IBEAM; 0 if absent.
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
C     Parse a row of integer PDG codes into IARR.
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
C     Build LEPDF_COL_HEL from row 8.
C     The grid's tag is the physical helicity of the column's parton,
C     antifermions included (muLb '+', muRb '-'), and MG5's NHEL is the
C     physical helicity too, so the tag is stored unchanged. (An earlier
C     version reversed it for charged antileptons and antiquarks.)
      IMPLICIT NONE
      INTEGER IBEAM
      CHARACTER*(*) HELLINE
      INTEGER I, L, ISTAT, NTOK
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
               CALL LEPDF_TAG_TO_INT(TOK(1:L), LEPDF_COL_HEL(NTOK,IBEAM))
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
         CALL LEPDF_TAG_TO_INT(TOK(1:L), LEPDF_COL_HEL(NTOK,IBEAM))
      ENDIF
      IF (NTOK .NE. LEPDF_NF(IBEAM)) THEN
         WRITE(*,*) 'LEPDF WARNING: helicity-tag row has ', NTOK,
     &        ' tokens, expected ', LEPDF_NF(IBEAM)
      ENDIF
      RETURN
      END SUBROUTINE LEPDF_BUILD_COLUMN_MAP

C     ==================================================================
      SUBROUTINE LEPDF_TAG_TO_INT(TOK, IHEL)
C     Convert a grid helicity tag ('-','+','0') to -1/+1/0.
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
C     True for the Z/gamma and h/Z_L interference codes (unsupported).
      IMPLICIT NONE
      INTEGER IPDG
      LEPDF_IS_UNSUPPORTED_INTERFERENCE = (IPDG.EQ.2223 .OR.
     &     IPDG.EQ.2523 .OR. IPDG.EQ.-2223 .OR. IPDG.EQ.-2523)
      RETURN
      END FUNCTION LEPDF_IS_UNSUPPORTED_INTERFERENCE

C     ==================================================================
      DOUBLE PRECISION FUNCTION LEPDF_XF(IBEAM, IPDG, IHEL, X, Q)
C     x*f(x,Q) for (beam, PDG, helicity), with the x_safe correction.
      IMPLICIT NONE
      INTEGER IBEAM, IPDG, IHEL
      DOUBLE PRECISION X, Q
      INTEGER ICOL, IX, IQ
      DOUBLE PRECISION LX, LQ, TX, TQ, F00, F10, F01, F11, RVAL
      DOUBLE PRECISION WINDOW, CVAL, BUMP, XX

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

C     x a rounding error above x_max (=1) is taken as x_max; MG5 can
C     produce it when x_safe is very close to 1.
      XX = X
      IF (XX .GT. LEPDF_XMAX(IBEAM) .AND.
     &    XX .LE. LEPDF_XMAX(IBEAM)*(1.0D0+1.0D-12)) XX=LEPDF_XMAX(IBEAM)
      IF (XX .LT. LEPDF_XMIN(IBEAM) .OR. XX .GT. LEPDF_XMAX(IBEAM)) THEN
         WRITE(*,*) 'LEPDF_XF ERROR: x out of range: ', X,
     &        ' beam', IBEAM
         STOP 1
      ENDIF
      IF (Q .LT. LEPDF_QMIN(IBEAM) .OR. Q .GT. LEPDF_QMAX(IBEAM)) THEN
         WRITE(*,*) 'LEPDF_XF ERROR: Q out of grid range: ', Q,
     &        ' beam', IBEAM, ' QMIN=', LEPDF_QMIN(IBEAM)
         STOP 1
      ENDIF

      LX = LOG10(XX)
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
C        Above x_safe use the calibrated top-hat instead of the grid.
         IF (ICOL .EQ. LEPDF_VALCOL1(IBEAM)) THEN
            CVAL = (1.D0-TQ)*LEPDF_CCOEF1(IQ,IBEAM)
     &           + TQ*LEPDF_CCOEF1(IQ+1,IBEAM)
         ELSE
            CVAL = (1.D0-TQ)*LEPDF_CCOEF2(IQ,IBEAM)
     &           + TQ*LEPDF_CCOEF2(IQ+1,IBEAM)
         ENDIF
         IF (XX .GE. LEPDF_XSAFE) THEN
            BUMP = 1.0D0/(1.0D0-LEPDF_XSAFE)
            LEPDF_XF = XX*CVAL*BUMP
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
C     Resolve grid (file > catalog id > sign of lpp) and load it.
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
C        lpp = +-3: electron/positron grid; otherwise muon/antimuon.
         IF (ABS(LPP_SIGN) .EQ. 3) THEN
            IF (LPP_SIGN .GT. 0) THEN
               RESOLVED = 'LePDF_e_6FS_0000.dat'
            ELSE
               RESOLVED = 'LePDF_eb_6FS_0000.dat'
            ENDIF
         ELSE IF (LPP_SIGN .GT. 0) THEN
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
C     Read SM parameters from the grid's .info file (optional).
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

C     .info name: DATFNAME with _0000.dat -> .info; else give up.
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
C     Warn on MZ/MH/MT mismatch with param_card; adopt grid alpha_s(MZ).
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

C        mb, mc are DGLAP thresholds in LePDF: print only.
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
C     Mass of PDGID from param_card Block MASS (no UFO variable names).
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
C        madevent runs in SubProcesses/P*/G*/.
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
C     Warn if PCVAL and INFOVAL differ by more than fraction TOL.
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
C     Filename for ID_CATALOG from lepdf_pdfsets.index.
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
