## The two-stage spatial field of the ignitions (fireSense_ignitionFit's `spatialField = "twoStage"`): a fit that has
## `modelList$spatialField` has each pixel's expected ignitions multiplied by exp(f); a pixel the field does not reach,
## or that is NA in it, has a factor of 1. The field is plain numbers (`fireSenseUtils::fitSpatialField()`).

## stage 1 predicts 1, 2, 3, 4 at the four coarse pixels
fieldFits <- function(...) toyIgInputs(list(byPixel(c(1, 2, 3, 4))), list(constant(1)), ...)

withField <- function(ins, ...) {
  ins$fireSense_IgnitionFitted$modelList$spatialField <- toyField(...)
  ins
}

test_that("a fit with a field has its expected ignitions multiplied by exp(f); the escapes are untouched", {
  sim <- toyIgRun(withField(fieldFits()))
  expect_equal(probVals(sim)[, "ignitionProb"], c(1, 2, 3, 4) * c(2, 0.5, 3, 1))   # pixel 4: no field, factor 1
  expect_equal(probVals(sim)[, "escapeProb"], rep(1, 4))
})

test_that("without a field the prediction is as before", {
  expect_equal(probVals(toyIgRun(fieldFits()))[, "ignitionProb"], c(1, 2, 3, 4))
  expect_identical(probVals(toyIgRun(fieldFits())), probVals(toyIgRun(withField(fieldFits(), pixelID = integer(0), f = numeric(0)))))
})

test_that("an NA in the field is a factor of 1", {
  expect_equal(probVals(toyIgRun(withField(fieldFits(), f = c(log(2), NA, log(3)))))[, "ignitionProb"], c(2, 2, 9, 4))
})

test_that("the field of a larger grid is projected to the prediction grid; cells it does not reach are 1", {
  big <- terra::rast(nrows = 4, ncols = 4, xmin = 0, xmax = 8, ymin = 0, ymax = 8, crs = "EPSG:3005", vals = 1)
  ## the toy pixels 1-4 are cells 9, 10, 13, 14 of the 4 x 4 grid (its lower left 2 x 2 block); the others hold 5, which no toy pixel reads
  sim <- toyIgRun(withField(fieldFits(), pixelID = c(9, 10, 13, 1, 2, 3), f = c(log(2), log(0.5), log(3), 5, 5, 5), grid = big))
  expect_equal(probVals(sim)[, "ignitionProb"], c(1, 2, 3, 4) * c(2, 0.5, 3, 1), tolerance = 1e-6)   # terra projects in single precision
})

test_that("the factor is made once, not every year", {
  made <- 0
  real <- fireSenseUtils::spatialFieldFactor
  testthat::local_mocked_bindings(spatialFieldFactor = function(...) { made <<- made + 1; real(...) }, .package = "fireSenseUtils")
  sim <- toyIgRun(withField(fieldFits()), times = list(start = 2001, end = 2003))
  expect_identical(made, 1)
  expect_equal(probVals(sim)[, "ignitionProb"], c(1, 2, 3, 4) * c(2, 0.5, 3, 1))
})

test_that("a fit with a field, saved and reloaded, predicts the same", {
  ins <- withField(fieldFits())
  f <- tempfile(fileext = ".rds"); on.exit(unlink(f))
  saveRDS(ins$fireSense_IgnitionFitted$modelList$spatialField, f)
  back <- ins; back$fireSense_IgnitionFitted$modelList$spatialField <- readRDS(f)
  expect_identical(probVals(toyIgRun(back)), probVals(toyIgRun(ins)))
})
