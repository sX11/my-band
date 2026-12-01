# WorkoutKit and strength training in Fitness on iOS 27

> Translated from upstream matheusdanoite/my-band (docs/research/workoutkit-strength-training.md, v1.4, 2026-11-05).

Analysis date: 2026-11-05

## Conclusion

A strength training session can be added to the Fitness/HealthKit ecosystem as an
`HKWorkout` using `HKWorkoutActivityType.traditionalStrengthTraining` or
`HKWorkoutActivityType.functionalStrengthTraining`. A workout saved in HealthKit
appears as the user's workout data and, on iOS, automatically contributes to the
Exercise and Move rings when there is associated active energy.

This is different from using WorkoutKit to create a planned workout. The public
WorkoutKit documentation describes syncing compositions to the Workout app on Apple
Watch, in a dedicated area with the app's identity. It does not document an API to
insert a strength workout directly into the native workout list of the Fitness app
on iPhone, nor to create a session the user can start as if it were a native Workout
modality without the Workout app/Apple Watch taking part.

Therefore:

- **Recording a completed strength session in Fitness/HealthKit:** supported.
- **Planning a strength session and sending it to Workout on Apple Watch:**
  potentially supported as a `CustomWorkout`, as long as the content can be
  represented as a composition of steps, goals and alerts.
- **Creating a new modality or a native individual exercise in the Fitness
  catalog:** there is no documented public API for this.
- **Writing directly to Fitness's interface or private database:** not supported
  and should not be attempted.

The public documentation consulted contains no iOS 27-specific change that alters
these limits. The conclusion is based on the public APIs currently documented;
undocumented future features cannot be treated as available.

## What WorkoutKit does

The WorkoutKit framework provides models to create, preview and sync workout
compositions:

- `CustomWorkout`: structured interval workout with steps, goals and alerts;
- `SingleGoalWorkout`: a single goal, such as distance, energy or time;
- `PacerWorkout`: distance and time goal;
- `SwimBikeRunWorkout`: composition for swimming, cycling and running.

After creating a composition, the app wraps it in a `WorkoutPlan`. This plan can be
opened in the Workout app on Apple Watch with `openInWorkoutApp()` or scheduled by
`WorkoutScheduler`, after user authorization. The documentation says scheduled
compositions appear in a dedicated area of the Workout app and include the app's
icon and name.

The key point is that these objects represent **planned compositions**, not a
generic write operation into the Fitness app's history. The framework page does not
list a specific strength training type nor an API to create custom exercises in the
Fitness catalog.

Primary source:

- [WorkoutKit](https://developer.apple.com/documentation/workoutkit)
- [WorkoutPlan](https://developer.apple.com/documentation/workoutkit/workoutplan)
- [Customizing workouts with WorkoutKit](https://developer.apple.com/documentation/workoutkit/customizing-workouts-with-workoutkit)

## How to record strength training in HealthKit/Fitness

`HKWorkout` requires an `HKWorkoutActivityType`, and the official enumeration
includes:

- `traditionalStrengthTraining`: strength training mainly with machines or free
  weights;
- `functionalStrengthTraining`: strength training mainly with free weights and
  body weight.

For gym strength training, `traditionalStrengthTraining` is the most precise match.
For functional circuits, calisthenics or functionally focused exercises,
`functionalStrengthTraining` is more suitable.

The app can build the workout with `HKWorkoutBuilder`, add heart rate and active
energy samples, finish with `finishWorkout`, and save the details associated with
the workout. The `HKWorkoutBuilder` documentation explicitly describes this
incremental flow and the creation/saving of the `HKWorkout` on finishing.

On iOS, the `HKWorkout` documentation states that workouts automatically contribute
to the Move and Exercise rings. The Move ring uses associated active energy
samples; the Exercise ring uses the workout's total duration. HealthKit can also
count the Stand ring for overlapping clock hours, according to system rules.

Primary sources:

- [HKWorkoutActivityType](https://developer.apple.com/documentation/healthkit/hkworkoutactivitytype)
- [HKWorkout](https://developer.apple.com/documentation/healthkit/hkworkout)
- [HKWorkoutBuilder](https://developer.apple.com/documentation/healthkit/hkworkoutbuilder)
- [Adding samples to a workout](https://developer.apple.com/documentation/healthkit/adding-samples-to-a-workout)
- [Workouts and activity rings](https://developer.apple.com/documentation/healthkit/workouts-and-activity-rings)

## Application to My Band

The repository already contains the right path for this case:

- `My Band/Health/HealthKitManager.swift` maps `WorkoutKind.strengthTraining`
  to `HKWorkoutActivityType.traditionalStrengthTraining`;
- the parser recognizes the Mi Band strength preset;
- the workout is built with `HKWorkoutBuilder`;
- the heart rate series is associated with the workout;
- the project already handles energy, metadata, route and effort when this data is
  available.

Thus, it is not necessary to use WorkoutKit to make the strength workout synced by
the Mi Band appear in Fitness. The suitable path is to keep recording an `HKWorkout`
in HealthKit. WorkoutKit would only be needed if the product also wants to create a
**workout plan** that the user starts or schedules on Apple Watch.

## Relevant limitations

1. **Individual exercises, sets, repetitions and load:** the public APIs consulted
   do not offer a generic model to add these items as native exercises in the
   Fitness catalog. They can be kept as the app's own metadata, but that does not
   guarantee that Fitness renders them as native fields.
2. **WorkoutKit does not replace HealthKit:** WorkoutKit plans/syncs the
   composition; HealthKit records and stores the workout and its samples.
3. **Fitness is not a UI API:** the public integration is done through HealthKit
   data. There is no public API to edit Fitness's screens, internal categories or
   private database.
4. **iOS 27:** the public documentation consulted does not declare a new strength
   training type or a new API for direct insertion into Fitness specific to iOS 27.
   `WorkoutKit` availability starts at iOS 17; the custom composition sample
   requires iOS 18 and watchOS 11 for the demonstrated flow.

## Recommendation

For My Band, keep the current architecture:

1. Map the strength preset to
   `HKWorkoutActivityType.traditionalStrengthTraining`.
2. Create the workout via `HKWorkoutBuilder`.
3. Associate active energy and heart rate with intervals consistent with the
   declared totals.
4. Use metadata for the session identifier, device and information that
   Fitness/HealthKit does not model as a native exercise.
5. Evaluate WorkoutKit separately only for a future "planned workout" feature on
   Apple Watch; not as a mechanism to "insert exercises" directly into Fitness.

## Complementary research with precise citations (2026-11-05)

### Facts documented by Apple

* **WorkoutKit is intended for compositions and for Workout on Apple Watch.** Apple
  describes the framework as responsible for creating/previewing workouts and
  syncing scheduled compositions to Workout on Apple Watch; it lists
  `CustomWorkout`, `SingleGoalWorkout`, `PacerWorkout` and `SwimBikeRunWorkout`
  ([WorkoutKit](https://developer.apple.com/documentation/workoutkit.md), lines
  25–44). The same page says the plan can be opened in Workout on Apple Watch
  and that scheduled compositions appear in a dedicated area with the app's icon
  and name ([WorkoutKit](https://developer.apple.com/documentation/workoutkit.md),
  lines 38–44).
* **`CustomWorkout` has steps/intervals, not a strength training model.** The public
  initializer takes activity, location, name, warmup, blocks and cooldown
  ([CustomWorkout](https://developer.apple.com/documentation/workoutkit/customworkout.md),
  lines 25–63). `WorkoutStep` exposes goal, alert and display name
  ([WorkoutStep](https://developer.apple.com/documentation/workoutkit/workoutstep.md),
  lines 25–44), while the documented goals are distance, energy, time, no goal
  and swimming ([WorkoutGoal](https://developer.apple.com/documentation/workoutkit/workoutgoal.md),
  lines 25–46). There are no documented fields for set, repetition, load or
  resistance; this supports the conclusion that WorkoutKit structures the flow of
  the workout, not a catalog of exercises.
* **`HKWorkout` is the physical activity record.** Apple defines `HKWorkout` as a
  sample that stores an activity; each workout requires an
  `HKWorkoutActivityType`, and additional samples can be associated later
  ([HKWorkout](https://developer.apple.com/documentation/healthkit/hkworkout.md),
  lines 25–45). The workout is also a container for detailed samples
  ([HKWorkout](https://developer.apple.com/documentation/healthkit/hkworkout.md),
  lines 45–52).
* **There are two explicit strength types.** `functionalStrengthTraining` is
  strength mainly with free weights and body weight; `traditionalStrengthTraining`
  is strength mainly with machines or free weights
  ([HKWorkoutActivityType](https://developer.apple.com/documentation/healthkit/hkworkoutactivitytype.md),
  lines 70–77).
* **On iOS, workouts affect the rings.** Apple says that on iOS workouts
  automatically contribute to Move and Exercise; Exercise uses the workout's
  duration and Move uses associated active energy samples. The Stand ring can also
  be incremented by overlapping hours ([HKWorkout, "Fill the Activity rings"](https://developer.apple.com/documentation/healthkit/hkworkout.md#Fill-the-Activity-rings),
  lines 54–64).
* **`HKWorkoutBuilder` saves the `HKWorkout`.** The builder collects samples/events
  and `finishWorkout` creates and saves the workout in HealthKit
  ([HKWorkoutBuilder](https://developer.apple.com/documentation/healthkit/hkworkoutbuilder.md),
  lines 25–39). The public API includes adding samples, metadata, events and
  activities, ending collection and finishing ([HKWorkoutBuilder](https://developer.apple.com/documentation/healthkit/hkworkoutbuilder.md),
  lines 41–101).
* **`HKWorkoutActivity` represents segments.** Apple gives as examples the parts of
  a multisport workout and the active/rest periods of intervals
  ([HKWorkoutActivity](https://developer.apple.com/documentation/healthkit/hkworkoutactivity.md),
  lines 25–37). The public fields are dates, duration, statistics, metadata,
  configuration and events ([HKWorkoutActivity](https://developer.apple.com/documentation/healthkit/hkworkoutactivity.md),
  lines 41–79); the documentation does not define an exercise entity with set,
  repetition and load.
* **Associated samples are measurements.** They add details such as energy,
  distance and heart rate; they do not change the workout's summary properties
  ([Adding samples to a workout](https://developer.apple.com/documentation/healthkit/adding-samples-to-a-workout.md),
  lines 25–50). Therefore, they must not be treated as an API for structured
  strength training exercises.
* **Writing goes to the HealthKit Store and depends on authorization.** Apple
  requires granular authorization to share types and instructs enabling HealthKit,
  configuring descriptions and calling `requestAuthorization(toShare:read:)`
  ([Authorizing access to health data](https://developer.apple.com/documentation/healthkit/authorizing-access-to-health-data.md),
  lines 25–75). The documentation itself says that, with permission, the app saves
  new samples to the HealthKit Store; without it, writing fails at authorization
  ([Authorizing access to health data](https://developer.apple.com/documentation/healthkit/authorizing-access-to-health-data.md),
  section "Check for authorization before saving data").

### iOS 26/27

* Apple published official material for workouts on iPhone/iPad in the iOS 26
  cycle: [Track workouts with HealthKit on iOS and iPadOS — WWDC25,
  session 322](https://developer.apple.com/videos/play/wwdc2025/322/). This
  confirms the session/builder flow on iPhone/iPad; it does not create a public
  model for sets/repetitions/load.
* The official iOS/watchOS 27 material on zones ([WWDC26, session
  207](https://developer.apple.com/videos/play/wwdc2026/207/)) covers heart rate
  zones and cycling power. `HKWorkoutZone` represents the limits of a zone, not an
  exercise, set, repetition or load
  ([HKWorkoutZone](https://developer.apple.com/documentation/healthkit/hkworkoutzone.md),
  lines 1–9 and 25–38).
* No new iOS 27 API for inserting individual strength training exercises into
  Fitness was found in the official sources consulted. This is a research
  conclusion about the public surface; it is not a statement about private APIs.

### Application verified in the repository

The project's current path already matches Apple's recommendation:

* `writeWorkouts` instantiates `HKWorkoutBuilder`, starts collection, adds samples
  and metadata, and calls `finishWorkout`
  (`My Band/Health/HealthKitManager.swift:388-509`);
* `WorkoutKind.strengthTraining` is mapped to
  `.traditionalStrengthTraining`
  (`My Band/Health/HealthKitManager.swift:640-657`).

### Revised conclusion

**Supported:** saving the completed strength workout as a HealthKit workout and
having it take part in the rings according to the associated data.
**Supported with a different scope:** using WorkoutKit for a structured, named and
scheduled plan in Workout on Apple Watch.
**Not documented as a public API:** creating native records in Fitness for
"bench press", "squat", sets, repetitions, load or progression.
**Inference of a limit:** no public API was found to directly edit Fitness's UI or
private database; the public write surface is the HealthKit Store.
