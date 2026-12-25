
-keep class com.loxcloud.clash.models.** { *; }

-keep class com.loxcloud.clash.service.models.** { *; }

# Gson serializes the observation and its run identity by field name.
-keep class com.loxcloud.clash.ServiceStateMachine$Observation { *; }
-keep class com.loxcloud.clash.common.RunId { *; }
