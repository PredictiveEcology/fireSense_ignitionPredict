defineModule(sim, list(
  name = "fireSense_ignitionPredict",
  description = paste(
    "Predicts the expected number of ignitions and of escapes per coarse pixel and year from the models fitted by",
    "fireSense_ignitionFit and fireSense_EscapeFit. It draws nothing: fireSense_burn draws the ignitions and escapes."),
  keywords = c("fire frequency", "additive property", "poisson", "negative binomial", "fireSense"),
  authors = c(
    person("Eliot", "McIntire", email = "eliot.mcintire@nrcan-rncan.gc.ca", role = c("aut", "cre")),
    person("Ian", "Eddy", email = "ian.eddy@nrcan-rncan.gc.ca", role = "aut"),
    person("Jean", "Marchal", email = "jean.d.marchal@gmail.com", role = "aut"),
    person("Alex M", "Chubaty", email = "achubaty@for-cast.ca", role = "ctb")
  ),
  childModules = character(),
  version = list(SpaDES.core = "0.1.0", fireSense_ignitionPredict = "1.2.0.9011"),
  timeframe = as.POSIXlt(c(NA, NA)),
  timeunit = "year",
  citation = list("citation.bib"),
  documentation = list("README.txt", "fireSense_ignitionPredict.Rmd"),
  reqdPkgs = list(
    "data.table", "magrittr", "terra", "xgboost (>= 3.0.0)",
    "PredictiveEcology/SpaDES.core@development (>= 3.0.4)",
    "PredictiveEcology/reproducible@development",
    "PredictiveEcology/fireSenseUtils@development (>= 0.2.3.9199)" # 9199: the fireSenseUtils PR that adds spatialFieldFactor() (TODO set to the version its merge is bumped to); 9195: fireSenseUtils#264 (yearClimateMultiplier() reads the logistic term, logisticYearCurve()); TODO change if another fireSenseUtils PR merges before #264; 9194: annualYearWeights(), standardiseYearClimate() (#263); 9184: yearClimateMeans(covariates, variable) unweighted, yearClimateMultiplier() norm; 9182: yearClimateColumn(), yearClimateMultiplier(); 9177: storedFitProblem(); 9168: foldModels(), foldMeanPrediction()
  ),
  loadOrder = list(after = "fireSense_dataPrepPredict"),
  parameters = bindrows(
    defineParameter("modelAlgorithm", "character", "xgboost", NA, NA,
                    paste("Algorithm used to fit the models; only `xgboost` is supported.",
                          "Must agree with the value in the other fireSense modules.")),
    defineParameter("rescaleVars", "logical", default = TRUE,
                    desc = paste("Rescale the covariates before predicting? With `xgboost` they are standardized",
                                 "with `scale()`. Must agree with the value in the other fireSense modules.")),
    defineParameter(".runInitialTime", "numeric", start(sim), NA, NA,
                    desc = "Time of the first prediction."
    ),
    defineParameter(".runInterval", "numeric", 1, NA, NA,
                    desc = "Interval between predictions, in years. `NA` predicts once."
    ),
    defineParameter(".saveInitialTime", "numeric", NA, NA, NA,
                    desc = "Time of the `save` event, which does nothing. `NA` means never."
    ),
    defineParameter(".plots", "character", "screen", NA, NA,
                    desc = paste("Passed to `types` in `Plots()`, e.g. \"screen\" (default), \"png\": the ignition and escape",
                                 "probability maps, and their product (the expected escaped fires per pixel), are plotted each `run`.",
                                 "`NA` or `NULL`: no plots.")
    ),
    defineParameter(".studyAreaName", "character", NA, NA, NA,
                    "Human-readable name for the study area used."),
    defineParameter(".useCache", "logical", FALSE, NA, NA,
                    desc = paste(
                      "Should this entire module be run with caching activated?",
                      "This is generally intended for data-type modules,",
                      "where stochasticity and time are not relevant"
                    )
    )
  ),
  inputObjects = bindrows(
    expectsInput("fireSense_EscapeFitted", "fireSense_EscapeFit",
                 desc = "Fitted escape models (`$modelList$model`, one per fold), from `fireSense_EscapeFit`.",
                 sourceURL = NA
    ),
    expectsInput("fireSense_IgnitionFittedList", "list",
                 desc = paste("Only with several fitted ELFs: one `fireSense_IgnitionFitted` per ELF, named by `ELFind`.",
                              "Each ELF's model predicts the coarse pixels of that ELF.")),
    expectsInput("fireSense_EscapeFittedList", "list",
                 desc = "Only with several fitted ELFs: one `fireSense_EscapeFitted` per ELF, named as `fireSense_IgnitionFittedList`."),
    expectsInput("rasterToMatchLargeELF", "SpatRaster",
                 desc = "Only with several fitted ELFs: each pixel's ELF (`ELFind`), from `fireSense_ELFs` with a `studyArea_fireSense`."),
    expectsInput("fireSense_IgnitionFitted", "fireSense_IgnitionFit",
                 desc = paste("Fitted ignition models (`$modelList$model`, one per fold) and `$modelList$fittingRes`,",
                              "from `fireSense_ignitionFit`."),
                 sourceURL = NA
    ),
    expectsInput("fireSense_igAndEscapePred_Covariates", "data.table",
                 desc = paste(
                   "This year's covariates, from `fireSense_dataPrepPredict`.",
                   "`pixelID` is the cell index of `ignitionFitRTM`."
                 )
    ),
    expectsInput("ignitionFitRTM", "SpatRaster",
                 desc = paste("The coarse grid of `fireSense_igAndEscapePred_Covariates`: from `fireSense_dataPrepFit`,",
                              "else `fireSense_dataPrepPredict`. The probability rasters are made on it.")),
  ),
  outputObjects = bindrows(
    createsOutput("fireSense_IgAndEscapeProbRas", "SpatRaster",
                  desc = paste("Two layers at the resolution of `ignitionFitRTM`, for every pixel with covariates:",
                               "`ignitionProb`, the expected number of ignitions per pixel and year, and `escapeProb`,",
                               "the expected number of escapes per pixel and year, given at least one ignition.",
                               "Both are means of the fitted distributions in `fireSense_IgAndEscapeDistribution`,",
                               "not probabilities. And two more, `ignitionYearSD` and `escapeYearSD`: the sd of the year",
                               "effect of each pixel's ELF's ignition and escape fit (`modelList$yearSD`, 0 for a fit without",
                               "one), with which `fireSense_burn` scales both means each year. And, only when a fit has a",
                               "fitted effect for the year `floor(time(sim))` (`modelList$yearEffects` of fireSense_ignitionFit),",
                               "`ignitionYearEffect` and `escapeYearEffect`: that multiplier (`NA` in an ELF without one), and",
                               "`ignitionYearEffectShape` and `escapeYearEffectShape`: the shape of its gamma posterior (`NA`: no",
                               "uncertainty), which `fireSense_burn` uses instead of the draw with `yearEffects = \"fitted\"`.")
    ),
    createsOutput("fireSense_IgAndEscapeDistribution", "list",
                  desc = paste("`list(ignition = , escape = )`: the objective of the fitted models (e.g. `\"count:poisson\"`),",
                               "which says how `fireSense_burn` draws from the means in `fireSense_IgAndEscapeProbRas`.")
    )
  )
))

#' Event dispatcher
#'
#' Events: `init`, `run` (predict, repeated every `.runInterval`), `save` (does nothing).
#'
#' @param sim A `simList`.
#' @param eventTime Time of the event.
#' @param eventType Name of the event.
#' @param debug Not used.
#'
#' @return The `simList`, invisibly.
doEvent.fireSense_ignitionPredict <- function(sim, eventTime, eventType, debug = FALSE) {
  moduleName <- currentModule(sim)

  switch(eventType,
         init = {
           sim <- scheduleEvent(sim, eventTime = P(sim)$.runInitialTime, moduleName, "run")

           if (!is.na(P(sim)$.saveInitialTime)) {
             sim <- scheduleEvent(sim, P(sim)$.saveInitialTime, moduleName, "save", .last())
           }
         },
         run = {
           sim <- IgnitionPredictRun(sim)
           if (!is.na(P(sim)$.runInterval)) {
             sim <- scheduleEvent(sim, time(sim) + P(sim)$.runInterval, moduleName, "run")
           }
         },
         save = {
           message("fireSense_ignitionPredict: the `save` event does nothing.")
         },
         warning(paste("Undefined event type: '", current(sim)[1, "eventType", with = FALSE],
                       "' in module '", current(sim)[1, "moduleName", with = FALSE], "'",
                       sep = ""
         ))
  )
  return(invisible(sim))
}

#' Predict this year's expected ignitions and escapes
#'
#' Averages the per-fold predictions of the ignition models and of the escape models, for every coarse
#' pixel with covariates (`fireSenseUtils::foldMeanPrediction()`), and gives each pixel its fits' year-effect sd
#' (`yearSDOf()`) and, when they have one, their fitted effect of this year (`yearEffectOf()`). A fit with a year
#' climate term (`modelList$yearClimate`, `fireSense_ignitionFit`'s `ignitionYearClimate` and `escapeYearClimate`) has its
#' expected ignitions, or escapes, multiplied by `yearClimateMultiplierOf()`, the same year's mean for both, and a fit
#' with a spatial field (`modelList$spatialField`, `fireSense_ignitionFit`'s `spatialField = "twoStage"`) has its expected
#' ignitions multiplied by `exp(f)` of the pixel (`spatialFieldFactorOf()`). Nothing is
#' drawn: `fireSense_burn` draws ignitions and escapes from these means,
#' with the distribution named in `fireSense_IgAndEscapeDistribution`.
#'
#' @param sim A `simList`.
#'
#' @return The `simList`, invisibly, with `fireSense_IgAndEscapeProbRas` and `fireSense_IgAndEscapeDistribution`.
IgnitionPredictRun <- function(sim) {
  igCovAll <- copy(sim$fireSense_igAndEscapePred_Covariates)
  ## Only pixels with no NA in any covariate are predicted, but the year climate term averages its covariate over the
  ## rows the fit's table would have (`fireSenseUtils::yearClimateMeans()`: only an NA in that covariate leaves a row
  ## out), so the ELF assignment is made once on all rows and each fit keeps both its rows.
  keep <- stats::complete.cases(igCovAll)
  igCov <- igCovAll[keep]

  paramCheckOtherMods(sim, "modelAlgorithm")
  rescaleVars <- paramCheckOtherMods(sim, "rescaleVars")
  # The models were fitted on covariates standardized once, over all fitting years; a year's
  #   own mean and sd would make every year look average.
  ## The fitted models: one ignition and one escape fit, or one of each per fitted ELF (named by ELF), each
  ## applied to the coarse pixels of its own ELF (sim$rasterToMatchLargeELF).
  fits <- ignitionFitsByELF(sim, igCovAll$pixelID)
  newRow <- cumsum(keep)
  fits <- lapply(fits, function(f) {
    f$allRows <- f$rows                       # into the covariates before `na.omit()`
    f$rows <- newRow[f$rows[keep[f$rows]]]    # into those predicted
    f
  })
  sim$fireSense_IgAndEscapeDistribution <- list(ignition = fitObjective(fits, "ign"),
                                                escape = fitObjective(fits, "esc"))
  stopIfStoredFitsProblem(fits, igCov)

  # From here, it makes predictions from each KFold, then averages them to get the expected counts for
  #   each cell; same for Escape (expected escapes given an ignition), for every cell.
  predsIgns <- predsEscs <- sdIgns <- sdEscs <- effIgns <- effEscs <- shapeIgns <- shapeEscs <- rep(NA_real_, NROW(igCov))
  year <- floor(time(sim) + 1e-9)  # a hindcast's reps are decimal years
  for (f in fits) {
    covsHere <- igCov[f$rows]
    # The models were fitted on covariates standardized once, over all fitting years; a year's
    #   own mean and sd would make every year look average.
    covsIgn <- if (rescaleVars) scaleAsFit(covsHere, f$ign$scaleData, "fireSense_IgnitionFitted") else covsHere
    covsEsc <- if (rescaleVars) scaleAsFit(covsHere, f$esc$scaleData, "fireSense_EscapeFitted") else covsHere
    ## `covariates` of `yearClimateMultiplierOf()` is read only by a fit with a term (lazy), the same year mean for both
    predsIgns[f$rows] <- fireSenseUtils::foldMeanPrediction(f$ign, covsIgn) * yearClimateMultiplierOf(f$ign, igCovAll[f$allRows]) *
      spatialFieldFactorOf(f$ign, f$elf, sim$ignitionFitRTM)[igCov$pixelID[f$rows]]
    predsEscs[f$rows] <- fireSenseUtils::foldMeanPrediction(f$esc, covsEsc) * yearClimateMultiplierOf(f$esc, igCovAll[f$allRows])
    sdIgns[f$rows] <- yearSDOf(f$ign)
    sdEscs[f$rows] <- yearSDOf(f$esc)
    effIgns[f$rows] <- yearEffectOf(f$ign, year)
    effEscs[f$rows] <- yearEffectOf(f$esc, year)
    shapeIgns[f$rows] <- yearEffectOf(f$ign, year, "shape")
    shapeEscs[f$rows] <- yearEffectOf(f$esc, year, "shape")
  }

  #for posterior analysis, and for fireSense_burn to draw from
  igProbRas <- rast(sim$ignitionFitRTM)
  igProbRas[igCov$pixelID] <- predsIgns
  escapeProbRas <- igProbRas
  escapeProbRas[igCov$pixelID] <- predsEscs
  sdIgnRas <- sdEscRas <- igProbRas
  sdIgnRas[igCov$pixelID] <- sdIgns
  sdEscRas[igCov$pixelID] <- sdEscs
  sim$fireSense_IgAndEscapeProbRas <- c(igProbRas, escapeProbRas, sdIgnRas, sdEscRas)
  names(sim$fireSense_IgAndEscapeProbRas) <- c("ignitionProb", "escapeProb", "ignitionYearSD", "escapeYearSD")
  ## the fitted effects of this year, only when a fit has one
  if (!all(is.na(c(effIgns, effEscs)))) {
    effLayers <- lapply(list(effIgns, effEscs, shapeIgns, shapeEscs), function(v) {
      r <- rast(sim$ignitionFitRTM)
      r[igCov$pixelID] <- v
      r
    })
    sim$fireSense_IgAndEscapeProbRas <- c(sim$fireSense_IgAndEscapeProbRas, rast(effLayers))
    names(sim$fireSense_IgAndEscapeProbRas)[5:8] <- c("ignitionYearEffect", "escapeYearEffect",
                                                      "ignitionYearEffectShape", "escapeYearEffectShape")
  }
  
  ## the year's ignition and escape probabilities, side by side, and their product: the expected number of escaped
  ## fires starting in each pixel this year. Where a pixel burns also depends on spread from other pixels, which
  ## only fireSense_burn's simulation gives.
  if (anyPlotting(Par$.plots)) {
    probs <- sim$fireSense_IgAndEscapeProbRas[[c("ignitionProb", "escapeProb")]]
    expectedEscapes <- probs[["ignitionProb"]] * probs[["escapeProb"]]
    names(expectedEscapes) <- "expectedEscapes"
    Plots(c(probs, expectedEscapes), types = Par$.plots,
          filename = paste0("IgnitionEscapeProbability_yr", time(sim)),
          deviceArgs = list(width = 10, height = 8, units = "in", res = 144))  # png() alone is 480 x 480 px
  }

  return(invisible(sim))
}

#' Supply default inputs
#'
#' There are none.
#'
#' @param sim A `simList`.
#'
#' @return The `simList`, invisibly.
.inputObjects <- function(sim) {
  return(invisible(sim))
}


# Standardize `covariates` with the center and scale the fit used (`scaleData`, the attributes of
#   the `scale()`d fitting covariates), not with their own. `pixelID` is a cell number, left alone.
scaleAsFit <- function(covariates, scaleData, fittedName) {
  if (is.null(scaleData)) {
    stop("rescaleVars is TRUE but sim$", fittedName, "$scaleData is NULL; ",
         "the covariates cannot be standardized as they were for the fit.")
  }
  covariates <- copy(covariates)
  center <- scaleData[["scaled:center"]]
  scale <- scaleData[["scaled:scale"]]
  for (v in setdiff(intersect(names(center), colnames(covariates)), "pixelID")) {
    set(covariates, NULL, v, (covariates[[v]] - center[[v]]) / scale[[v]])
  }
  covariates
}

#' The fitted models, per ELF
#'
#' With `sim$fireSense_IgnitionFittedList` and `sim$fireSense_EscapeFittedList` (named by `ELFind`), each
#' coarse pixel is assigned to its ELF from `sim$rasterToMatchLargeELF` (the value at the pixel's centre)
#' and gets that ELF's models. Otherwise all pixels get `sim$fireSense_IgnitionFitted` and
#' `sim$fireSense_EscapeFitted`.
#'
#' @param sim A `simList`.
#' @param pixelID the cells of `sim$ignitionFitRTM` to predict.
#' @return list, one element per fit, each with `ign`, `esc`, `rows` (indices into `pixelID`) and `elf` (its name).
ignitionFitsByELF <- function(sim, pixelID) {
  ignL <- sim$fireSense_IgnitionFittedList
  if (length(ignL) > 1L) {
    escL <- sim$fireSense_EscapeFittedList
    if (!setequal(names(ignL), names(escL)))
      stop("fireSense_ignitionPredict: fireSense_IgnitionFittedList and fireSense_EscapeFittedList must name ",
           "the same ELFs")
    if (is.null(sim$rasterToMatchLargeELF))
      stop("fireSense_ignitionPredict: several ignition fits need sim$rasterToMatchLargeELF to say which ELF ",
           "each pixel is in")
    elfCoarse <- postProcess(sim$rasterToMatchLargeELF, to = sim$ignitionFitRTM, method = "near")
    v <- terra::values(elfCoarse[[1]], mat = FALSE)[pixelID]
    lv <- terra::levels(elfCoarse[[1]])[[1]]
    elf <- if (is.data.frame(lv) && NCOL(lv) >= 2) as.character(lv[[2]][match(v, lv[[1]])]) else as.character(v)
    noELF <- sum(!elf %in% names(ignL))
    if (noELF > 0)
      warning("fireSense_ignitionPredict: ", noELF, " coarse pixels are in no ELF with an ignition fit; ",
              "they get no ignitions", call. = FALSE)
    return(lapply(names(ignL), function(id)
      list(ign = ignL[[id]], esc = escL[[id]], rows = which(elf == id), elf = id)))
  }
  list(list(ign = sim$fireSense_IgnitionFitted, esc = sim$fireSense_EscapeFitted,
            rows = seq_along(pixelID), elf = "(one fit)"))
}

## the elements of a fit in `ignitionFitsByELF()`, and what they are called in messages
fitProcesses <- c(ign = "ignition", esc = "escape")

#' Stop if a stored fit cannot predict these covariates
#'
#' For every ELF and for ignition and escape, `fireSenseUtils::storedFitProblem()`: the fit's boosters must be
#' Poisson counts and use only features among the covariates to predict (scaling does not change their names).
#'
#' @param fits The result of `ignitionFitsByELF()`.
#' @param covariates The covariates to predict, a `data.table`.
#' @return `NULL`, invisibly; stops with the ELF, process and reason of the first fit that has a problem.
stopIfStoredFitsProblem <- function(fits, covariates) {
  for (f in fits) for (process in names(fitProcesses)) {
    problem <- fireSenseUtils::storedFitProblem(f[[process]], covariates)
    if (!is.null(problem))
      stop("fireSense_ignitionPredict: the stored ", fitProcesses[[process]], " fit of ELF ", f$elf,
           " cannot predict these covariates: ", problem, ". Refit it (fireSense_ignitionFit `doFit = TRUE`) ",
           "or name a ledger file made with these covariates (`ignitionFitFilename`).", call. = FALSE)
  }
  invisible(NULL)
}

#' The sd of a fit's year effect
#'
#' `fireSense_ignitionFit` stores it as `modelList$yearSD`; a fit stored before that has none, which is 0:
#' no year effect, as before.
#'
#' @param fit A `fireSense_IgnitionFitted` or `fireSense_EscapeFitted`.
#' @return One number.
yearSDOf <- function(fit) {
  sd <- fit$modelList$yearSD
  if (is.null(sd)) 0 else sd
}

#' The spatial field factor of a fit's expected ignitions, on the grid to predict
#'
#' `fireSense_ignitionFit` stores, with `spatialField = "twoStage"`, `modelList$spatialField`: the field `f`
#' (`fireSenseUtils::fitSpatialField()`), constant in time. The expected ignitions of each pixel are multiplied by
#' `exp(f)` (`fireSenseUtils::spatialFieldFactor()`: 1 for a pixel the field does not reach, or `NA` in it, and for a fit
#' without a field). The factor of every cell of `template` is made once per fit, rasterised and projected to the grid
#' to predict, and kept in `mod$spatialFactor` for the following years; it is made again if the fit's field is not
#' the kept one.
#'
#' @param fit A `fireSense_IgnitionFitted`.
#' @param elf The fit's name in `ignitionFitsByELF()`, which keeps the factors of the ELFs apart.
#' @param template `sim$ignitionFitRTM`, the grid to predict on.
#' @return Numeric, one per cell of `template`; all 1 for a fit without a field.
spatialFieldFactorOf <- function(fit, elf, template) {
  field <- fit$modelList$spatialField
  kept <- mod$spatialFactor[[elf]]
  if (is.null(kept) || !identical(kept$field, field))
    mod$spatialFactor[[elf]] <- list(field = field, factor = fireSenseUtils::spatialFieldFactor(field, template))
  mod$spatialFactor[[elf]]$factor
}

#' The year climate multiplier of a fit's expected ignitions or escapes
#'
#' `fireSense_ignitionFit` stores `modelList$yearClimate` (`list(variable, center, scale, beta, norm)`) with a year
#' climate term; the multiplier is `fireSenseUtils::yearClimateMultiplier()` of this year's mean of the raw covariate
#' over the fit's pixels, `fireSenseUtils::yearClimateMeans()`, the same definition the fit used (the ignition covariates' means, for an escape fit too) (unweighted mean over
#' the rows with the variable and with core: it needs the `coreFraction` column `fireSense_dataPrepPredict` adds). A fit without the term (older fits) gives 1, and so does a year with no
#' usable row, with a warning. Stops if the covariates hold more than one year, or lack the variable or `coreFraction`.
#'
#' @param fit A `fireSense_IgnitionFitted` or `fireSense_EscapeFitted`.
#' @param covariates The raw (not standardised) covariates of the fit's pixels, one year, before `na.omit()` (`f$allRows` of `IgnitionPredictRun()`); not used (not evaluated) by a fit without the term.
#' @return One number.
yearClimateMultiplierOf <- function(fit, covariates) {
  yc <- fit$modelList$yearClimate
  if (is.null(yc)) return(1)
  if (is.null(covariates[[fireSenseUtils::coreFractionTxt]]))
    stop("fireSense_ignitionPredict: the fit has a year climate term, which averages the core pixels, but the ",
         "covariates to predict have no `", fireSenseUtils::coreFractionTxt, "` column; ",
         "fireSense_dataPrepPredict adds it (fireSenseUtils >= 0.2.3.9184).", call. = FALSE)
  m <- fireSenseUtils::yearClimateMeans(covariates, yc$variable)
  if (nrow(m) > 1L)
    stop("fireSense_ignitionPredict: the covariates to predict hold ", nrow(m), " years (", paste(m$year, collapse = ", "),
         "), but the year climate term is of one year.", call. = FALSE)
  if (nrow(m) == 0L || !is.finite(m$mean)) {
    warning("fireSense_ignitionPredict: no ", yc$variable, " to give the year climate multiplier of this year's ",
            "ignitions; it is 1.", call. = FALSE)
    return(1)
  }
  fireSenseUtils::yearClimateMultiplier(yc, m$mean)
}

#' A fit's fitted year effect of one year
#'
#' `fireSense_ignitionFit` stores, with both processes fitted, `modelList$yearEffects`: one row per fit year,
#' `year` and `multiplier`, the effect a hindcast of that year may use instead of a draw (`fireSense_burn`'s
#' `yearEffects = "fitted"`).
#'
#' @param fit A `fireSense_IgnitionFitted` or `fireSense_EscapeFitted`.
#' @param year The fire year, e.g. `floor(time(sim))`.
#' @param column `"multiplier"` (the posterior mean) or `"shape"` (of its gamma posterior, which fireSense_burn
#'   draws each rep's multiplier from).
#' @return One number; `NA` for a year the fit has no effect for, or a fit stored without them.
yearEffectOf <- function(fit, year, column = "multiplier") {
  ye <- fit$modelList$yearEffects
  if (is.null(ye) || is.null(ye[[column]])) NA_real_ else ye[[column]][match(year, ye$year)]
}

#' The objective the fitted models were fitted with
#'
#' `fireSense_burn` draws from the predicted means with the distribution this implies, so every fold of
#' every ELF must have been fitted with the same one.
#'
#' @param fits The result of `ignitionFitsByELF()`.
#' @param process `"ign"` (ignition) or `"esc"` (escape).
#'
#' @return The objective, e.g. `"count:poisson"`.
fitObjective <- function(fits, process) {
  what <- fitProcesses[[process]]
  perELF <- lapply(fits, function(f) {
    obj <- fireSenseUtils::xgbObjective(fireSenseUtils::foldModels(f[[process]]))
    if (anyNA(obj))
      stop("fireSense_ignitionPredict: cannot read the objective of a fitted ", what,
           " model (`fireSenseUtils::xgbObjective()` found none); fireSense_burn needs it to draw from the predictions")
    if (length(unique(obj)) > 1L)
      stop("fireSense_ignitionPredict: the folds of the ", what, " model of ELF ", f$elf,
           " have different objectives: ", paste(unique(obj), collapse = ", "))
    obj[[1L]]
  })
  if (length(unique(unlist(perELF))) > 1L)
    stop("fireSense_ignitionPredict: the ELFs' ", what, " models have different objectives: ",
         paste0(vapply(fits, `[[`, "", "elf"), " (", unlist(perELF), ")", collapse = ", "))
  perELF[[1L]]
}
